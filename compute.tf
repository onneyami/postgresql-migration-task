# Source Compute Engine VM
resource "google_compute_instance" "pg_source_vm" {
  name         = "pg-source-vm"
  machine_type = "e2-medium"
  zone         = var.zone
  tags         = ["pg-source"]

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 20
    }
  }

  network_interface {
    network    = google_compute_network.lab_vpc.id
    subnetwork = google_compute_subnetwork.lab_subnet.id
    access_config {} # Assigns ephemeral Public IP
  }

  metadata_startup_script = templatefile("${path.module}/startup.sh", {
    db_password = var.db_password
  })

  depends_on = [google_compute_firewall.allow_http_postgres]
}