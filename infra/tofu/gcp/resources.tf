resource "google_compute_network" "swiftdrop_vpc" {
  name                    = "swiftdrop-vpc"
  auto_create_subnetworks = false

  lifecycle { ignore_changes = all }
}

resource "google_compute_subnetwork" "swiftdrop" {
  name          = "swiftdrop-us-central1"
  region        = var.region
  network       = google_compute_network.swiftdrop_vpc.id
  ip_cidr_range = "10.10.0.0/20"

  lifecycle { ignore_changes = all }
}

resource "google_container_cluster" "swiftdrop" {
  name                = "swiftdrop-gke"
  location            = var.zone
  initial_node_count  = 1
  deletion_protection = false

  lifecycle { ignore_changes = all }
}

resource "google_container_node_pool" "default" {
  name       = "default-pool"
  cluster    = google_container_cluster.swiftdrop.id
  location   = var.zone
  node_count = 1

  lifecycle { ignore_changes = all }
}

resource "google_artifact_registry_repository" "swiftdrop" {
  location      = var.region
  repository_id = "swiftdrop"
  format        = "DOCKER"

  lifecycle { ignore_changes = all }
}

resource "google_secret_manager_secret" "gke_env" {
  secret_id = "swiftdrop-gke-env"

  replication {
    auto {}
  }

  lifecycle { ignore_changes = all }
}

resource "google_compute_global_address" "gateway" {
  name = "swiftdrop-gke-gw"

  lifecycle { ignore_changes = all }
}

resource "google_certificate_manager_certificate" "sslip" {
  name     = "swiftdrop-sslip-cert"
  location = "global"

  managed {
    domains = ["136.68.239.84.sslip.io"]
  }

  lifecycle { ignore_changes = all }
}

resource "google_certificate_manager_certificate_map" "public" {
  name = "swiftdrop-cert-map"

  lifecycle { ignore_changes = all }
}

resource "google_certificate_manager_certificate_map_entry" "public" {
  name         = "swiftdrop-entry"
  map          = google_certificate_manager_certificate_map.public.name
  certificates = [google_certificate_manager_certificate.sslip.id]
  hostname     = "136.68.239.84.sslip.io"

  lifecycle { ignore_changes = all }
}

resource "google_storage_bucket" "audit" {
  name                        = "swiftdrop-teardown-audit-827393111950"
  location                    = "US-CENTRAL1"
  uniform_bucket_level_access = true

  retention_policy {
    retention_period = 2592000
  }

  versioning { enabled = true }

  lifecycle { ignore_changes = all }
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"

  lifecycle { ignore_changes = all }
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub Actions"
  oidc { issuer_uri = "https://token.actions.githubusercontent.com" }
  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  attribute_condition = "assertion.repository==\"Vineth-R/swiftdrop\""

  lifecycle { ignore_changes = all }
}

resource "google_service_account" "gke_node" {
  account_id = "swiftdrop-gke-node"
  lifecycle { ignore_changes = all }
}

resource "google_service_account" "eso" {
  account_id = "swiftdrop-eso"
  lifecycle { ignore_changes = all }
}

resource "google_service_account" "ci" {
  account_id = "swiftdrop-ci"
  lifecycle { ignore_changes = all }
}

resource "google_compute_firewall" "gke_all" {
  allow {
    protocol = "tcp"
  }
  name    = "gke-swiftdrop-gke-cf2b43b0-all"
  network = google_compute_network.swiftdrop_vpc.name
  lifecycle { ignore_changes = all }
}

resource "google_compute_firewall" "gke_vms" {
  allow {
    protocol = "tcp"
  }
  name    = "gke-swiftdrop-gke-cf2b43b0-vms"
  network = google_compute_network.swiftdrop_vpc.name
  lifecycle { ignore_changes = all }
}

resource "google_compute_firewall" "gke_gateway" {
  allow {
    protocol = "tcp"
  }
  name    = "gkegw1-hprb-l7-swiftdrop-vpc-global"
  network = google_compute_network.swiftdrop_vpc.name
  lifecycle { ignore_changes = all }
}

resource "google_billing_budget" "gke_dev" {
  billing_account = "012FFB-8BE5B9-C5B19E"
  display_name    = "SwiftDrop GKE dev (100 USD, 10 USD steps)"
  amount {
    specified_amount {
      currency_code = "USD"
      units         = "100"
    }
  }
  budget_filter {
    projects = ["projects/sharp-maker-516018-j7"]
  }
  lifecycle { ignore_changes = all }
}

resource "google_storage_bucket" "tofu_state" {
  name                        = "swiftdrop-tofu-state-827393111950"
  location                    = "US-CENTRAL1"
  uniform_bucket_level_access = true
  versioning { enabled = true }
  lifecycle { ignore_changes = all }
}
