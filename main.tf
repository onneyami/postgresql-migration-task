# Enable required GCP APIs
resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "sqladmin.googleapis.com",
    "datamigration.googleapis.com"
  ])
  service            = each.key
  disable_on_destroy = false
}

# Firewall Rule for HTTP (PHP App) & PostgreSQL (DMS)
resource "google_compute_firewall" "allow_http_postgres" {
  name    = "allow-http-and-postgres"
  network = google_compute_network.lab_vpc.name

  allow {
    protocol = "tcp"
    ports    = ["80", "5432"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["pg-source"]

  depends_on = [google_project_service.apis]
}

# Destination Cloud SQL Instance (Managed by DMS)
resource "google_sql_database_instance" "pg_dest_cloudsql" {
  name                 = "pg-dest-cloudsql"
  database_version     = "POSTGRES_16"
  region               = var.region
  deletion_protection  = false
  master_instance_name = google_database_migration_service_connection_profile.source_profile.connection_profile_id

  replica_configuration {
    failover_target = false
  }

  settings {
    edition = "ENTERPRISE"
    tier    = "db-custom-1-3840"

    ip_configuration {
      ipv4_enabled = true
      authorized_networks {
        name  = "source-vm-php-app"
        value = "${google_compute_instance.pg_source_vm.network_interface[0].access_config[0].nat_ip}/32"
      }
    }
  }

  depends_on = [google_database_migration_service_connection_profile.source_profile]
}