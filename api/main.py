import logging

from dotenv import load_dotenv
from fastapi import FastAPI
from fastapi.responses import RedirectResponse
from fastapi.responses import Response
from prometheus_client import Counter, CONTENT_TYPE_LATEST, generate_latest, Histogram
from routers.journal_router import router as journal_router
from time import perf_counter

load_dotenv()

# Configure basic console logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler()
    ]
)

logger = logging.getLogger(__name__)

app = FastAPI(title="LearningSteps API - an Azure AKS and IaC exercise.", description="A simple learning journal API for tracking daily work, struggles, and intentions")
app.include_router(journal_router)

HTTP_REQUESTS = Counter(
    "learningsteps_http_requests_total",
    "Number of HTTP requests that returned a response",
)

HTTP_REQUEST_DURATION = Histogram(
    "learningsteps_http_request_duration_seconds",
    "Time spent handling an HTTP request in seconds",
)

@app.middleware("http")
async def count_requests(request, call_next):
    started_at = perf_counter()
    response = await call_next(request)

    if request.url.path != "/metrics":
        HTTP_REQUESTS.inc()
        HTTP_REQUEST_DURATION.observe(perf_counter() - started_at)

    return response

@app.get("/", include_in_schema=False)
def root():
    return RedirectResponse(url="/docs")

@app.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(
        content=generate_latest(),
        headers={"Content-Type": CONTENT_TYPE_LATEST},
    )


# Log when the app starts
logger.info("LearningSteps API started successfully")
