# DMS Source Connection Profile
resource "google_database_migration_service_connection_profile" "source_profile" {
  location              = var.region
  connection_profile_id = "vm-postgres-source"
  display_name          = "Compute Engine PostgreSQL Source"

  postgresql {
    host     = google_compute_instance.pg_source_vm.network_interface[0].access_config[0].nat_ip
    port     = 5432
    username = "dms_user"
    password = var.db_password
  }

  depends_on = [google_compute_instance.pg_source_vm]
}

# DMS Destination Connection Profile (Points to Cloud SQL)
resource "google_database_migration_service_connection_profile" "dest_profile" {
  location              = var.region
  connection_profile_id = "cloudsql-postgres-dest"
  display_name          = "Cloud SQL PostgreSQL Destination"

  postgresql {
    host                = google_sql_database_instance.pg_dest_cloudsql.public_ip_address
    port                = 5432
    username            = "postgres"
    password            = var.db_password
    cloud_sql_id        = google_sql_database_instance.pg_dest_cloudsql.name
  }
}

# DMS Continuous Migration Job
resource "google_database_migration_service_migration_job" "pg_migration" {
  location              = var.region
  migration_job_id      = "vm-to-cloudsql-job"
  display_name          = "VM to Cloud SQL Continuous Migration"
  type                  = "CONTINUOUS"
  source                = google_database_migration_service_connection_profile.source_profile.name
  destination           = google_database_migration_service_connection_profile.dest_profile.name

  static_ip_connectivity {} # Uses IP allowlisting
}