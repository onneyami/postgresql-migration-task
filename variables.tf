variable "project_id" {
  description = "GCP Project ID"
  type        = string
}

variable "region" {
  description = "GCP Region for all resources"
  type        = string
  default     = "europe-north1"
}

variable "zone" {
  description = "GCP Zone for Compute Engine"
  type        = string
  default     = "europe-north1-a"
}

variable "db_password" {
  description = "Password for PostgreSQL dms_user and Cloud SQL postgres user"
  type        = string
  sensitive   = true
  default     = "StrongPassword123!"
}