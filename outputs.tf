output "php_app_url" {
  value = "http://${google_compute_instance.pg_source_vm.network_interface[0].access_config[0].nat_ip}/index.php"
}

output "cloudsql_public_ip" {
  value = google_sql_database_instance.pg_dest_cloudsql.public_ip_address
}