variable "ExemptPrincipalObjectID" {
  description = "Entra object ID allowed to deploy to non-matching location to its resource group's location."
  type        = string
}

variable "ExemptedLocation" {
  description = "Exempted location"
  type        = string
}

variable "bootstrap_image_tag" {
  description = "Existing commit SHA tag of the learningsteps image containing asyncpg and azure-identity"
  type        = string
}
