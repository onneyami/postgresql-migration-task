# Create a dedicated VPC Network
resource "google_compute_network" "lab_vpc" {
  name                    = "pg-migration-vpc"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

# Create a Subnet in your region
resource "google_compute_subnetwork" "lab_subnet" {
  name          = "pg-migration-subnet"
  ip_cidr_range = "10.10.0.0/24"
  region        = var.region
  network       = google_compute_network.lab_vpc.id
}