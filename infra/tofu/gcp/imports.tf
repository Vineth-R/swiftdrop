import {
  to = google_compute_network.swiftdrop_vpc
  id = "projects/sharp-maker-516018-j7/global/networks/swiftdrop-vpc"
}

import {
  to = google_compute_subnetwork.swiftdrop
  id = "projects/sharp-maker-516018-j7/regions/us-central1/subnetworks/swiftdrop-us-central1"
}

import {
  to = google_container_cluster.swiftdrop
  id = "sharp-maker-516018-j7/us-central1-a/swiftdrop-gke"
}

import {
  to = google_container_node_pool.default
  id = "sharp-maker-516018-j7/us-central1-a/swiftdrop-gke/default-pool"
}

import {
  to = google_artifact_registry_repository.swiftdrop
  id = "projects/sharp-maker-516018-j7/locations/us-central1/repositories/swiftdrop"
}

import {
  to = google_secret_manager_secret.gke_env
  id = "projects/sharp-maker-516018-j7/secrets/swiftdrop-gke-env"
}

import {
  to = google_compute_global_address.gateway
  id = "projects/sharp-maker-516018-j7/global/addresses/swiftdrop-gke-gw"
}

import {
  to = google_certificate_manager_certificate.sslip
  id = "projects/sharp-maker-516018-j7/locations/global/certificates/swiftdrop-sslip-cert"
}

import {
  to = google_certificate_manager_certificate_map.public
  id = "projects/sharp-maker-516018-j7/locations/global/certificateMaps/swiftdrop-cert-map"
}

import {
  to = google_certificate_manager_certificate_map_entry.public
  id = "projects/sharp-maker-516018-j7/locations/global/certificateMaps/swiftdrop-cert-map/certificateMapEntries/swiftdrop-entry"
}

import {
  to = google_storage_bucket.audit
  id = "swiftdrop-teardown-audit-827393111950"
}

import {
  to = google_iam_workload_identity_pool.github
  id = "projects/sharp-maker-516018-j7/locations/global/workloadIdentityPools/github"
}

import {
  to = google_iam_workload_identity_pool_provider.github
  id = "projects/sharp-maker-516018-j7/locations/global/workloadIdentityPools/github/providers/github"
}

import {
  to = google_service_account.gke_node
  id = "projects/sharp-maker-516018-j7/serviceAccounts/swiftdrop-gke-node@sharp-maker-516018-j7.iam.gserviceaccount.com"
}

import {
  to = google_service_account.eso
  id = "projects/sharp-maker-516018-j7/serviceAccounts/swiftdrop-eso@sharp-maker-516018-j7.iam.gserviceaccount.com"
}

import {
  to = google_service_account.ci
  id = "projects/sharp-maker-516018-j7/serviceAccounts/swiftdrop-ci@sharp-maker-516018-j7.iam.gserviceaccount.com"
}

import {
  to = google_compute_firewall.gke_all
  id = "projects/sharp-maker-516018-j7/global/firewalls/gke-swiftdrop-gke-cf2b43b0-all"
}

import {
  to = google_compute_firewall.gke_vms
  id = "projects/sharp-maker-516018-j7/global/firewalls/gke-swiftdrop-gke-cf2b43b0-vms"
}

import {
  to = google_compute_firewall.gke_gateway
  id = "projects/sharp-maker-516018-j7/global/firewalls/gkegw1-hprb-l7-swiftdrop-vpc-global"
}

import {
  to = google_billing_budget.gke_dev
  id = "billingAccounts/012FFB-8BE5B9-C5B19E/budgets/45ff61f8-1cee-4957-a5fe-c0ff81ac0885"
}

import {
  to = google_storage_bucket.tofu_state
  id = "swiftdrop-tofu-state-827393111950"
}
