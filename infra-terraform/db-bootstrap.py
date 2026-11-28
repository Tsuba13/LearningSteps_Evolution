"""One-time AKS Job entry point for the LearningSteps PostgreSQL schema."""
import asyncio
import os
import ssl

import asyncpg
from azure.identity.aio import WorkloadIdentityCredential


def identifier(value):
    # PostgreSQL parameters bind values only. Quote identifiers used in DDL.
    return '"' + value.replace('"', '""') + '"'


async def bootstrap():
    env = os.environ
    db_name = env["APP_DATABASE"]
    role = env["APP_ROLE"]
    oid = env["APP_PRINCIPAL_ID"]
    async with WorkloadIdentityCredential() as identity:
        token = await identity.get_token(
            "https://ossrdbms-aad.database.windows.net/.default"
        )
    options = dict(
        host=env["PGHOST"], user=env["PGADMIN"], password=token.token,
        ssl=ssl.create_default_context(), timeout=20, command_timeout=60,
    )
    admin = await asyncpg.connect(database="postgres", **options)
    try:
        print("Connected to postgres as", await admin.fetchval("SELECT current_user"), flush=True)
        # Serialize overlapping runs, including CREATE DATABASE outside a transaction.
        await admin.execute("SELECT pg_advisory_lock(713421586)")
        if not await admin.fetchval("SELECT EXISTS(SELECT FROM pg_database WHERE datname=$1)", db_name):
            await admin.execute(f"CREATE DATABASE {identifier(db_name)}")

        async with admin.transaction():
            exists = await admin.fetchval("SELECT EXISTS(SELECT FROM pg_roles WHERE rolname=$1)", role)
            if not exists:
                await admin.fetchval(
                    "SELECT * FROM pg_catalog.pgaadauth_create_principal_with_oid("
                    "$1, $2, 'service', false, false)", role, oid,
                )
            # Alias output fields by position to avoid casing differences.
            mapped = await admin.fetchval("""
                SELECT EXISTS (
                    SELECT FROM pg_catalog.pgaadauth_list_principals(false)
                        AS p(role_name, principal_type, object_id, tenant_id, mfa, is_admin)
                    WHERE role_name = $1 AND principal_type = 'service'
                      AND object_id::uuid = $2::text::uuid
                      AND tenant_id::uuid = $3::text::uuid AND is_admin = 0
                )
            """, role, oid, env["AZURE_TENANT_ID"])
            if not mapped:
                raise RuntimeError("Unexpected Entra mapping for app role; stopping before grants.")
            await admin.execute(f"GRANT CONNECT ON DATABASE {identifier(db_name)} TO {identifier(role)}")

        db = await asyncpg.connect(database=db_name, **options)
        try:
            async with db.transaction():
                await db.execute("""
                    CREATE TABLE IF NOT EXISTS public.entries (
                        id VARCHAR PRIMARY KEY,
                        data JSONB NOT NULL,
                        created_at TIMESTAMPTZ NOT NULL,
                        updated_at TIMESTAMPTZ NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS idx_entries_created_at ON public.entries(created_at);
                    CREATE INDEX IF NOT EXISTS idx_entries_data_gin ON public.entries USING GIN (data);
                """)
                await db.execute(f"GRANT USAGE ON SCHEMA public TO {identifier(role)}")
                await db.execute(
                    f"GRANT SELECT, INSERT, UPDATE, DELETE ON public.entries TO {identifier(role)}"
                )
        finally:
            await db.close()
    finally:
        await admin.close()  # Also releases the session advisory lock.
    print("Bootstrap complete: app login, entries table, indexes and grants are ready.", flush=True)


if __name__ == "__main__":
    asyncio.run(bootstrap())
