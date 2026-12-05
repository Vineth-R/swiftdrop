terraform {
  backend "gcs" {
    bucket = "swiftdrop-tofu-state-827393111950"
    prefix = "neon"
  }
  required_version = ">= 1.11.0"
  required_providers {
    neon = {
      source  = "neondatabase/neon"
      version = "0.19.0-beta.4"
    }
  }
}

provider "neon" {}

variable "project_id" {
  type    = string
  default = "proud-rice-63339713"
}

variable "parent_branch_id" {
  type    = string
  default = "br-round-paper-beim4u2g"
}

variable "branch_id" {
  type    = string
  default = "br-falling-voice-ben0wsgo"
}

variable "database_name" {
  type    = string
  default = "swiftdrop_gke"
}

variable "bucket_name" {
  type    = string
  default = "swiftdrop-gke-proofs"
}

data "neon_project" "swiftdrop" {
  id = var.project_id
}

import {
  to = neon_branch.gke_dev
  id = "${var.project_id}/${var.branch_id}"
}

resource "neon_branch" "gke_dev" {
  project_id = var.project_id
  parent_id  = var.parent_branch_id
  name       = "gke-dev"

  lifecycle {
    prevent_destroy = true
  }
}

import {
  to = neon_database.swiftdrop_gke
  id = "${var.project_id}/${var.branch_id}/${var.database_name}"
}

resource "neon_database" "swiftdrop_gke" {
  project_id = var.project_id
  branch_id  = var.branch_id
  name       = var.database_name
  owner_name = "neondb_owner"

  lifecycle {
    prevent_destroy = true
  }
}

import {
  to = neon_bucket.proofs
  id = "${var.project_id}/${var.branch_id}/${var.bucket_name}"
}

resource "neon_bucket" "proofs" {
  project_id   = var.project_id
  branch_id    = var.branch_id
  name         = var.bucket_name
  access_level = "private"

  lifecycle {
    prevent_destroy = true
  }
}

import {
  to = neon_service_credential.storage
  id = "${var.project_id}/${var.branch_id}/nak_live_1d8b3ef3e9174153ab1443cb06ded88c"
}

resource "neon_service_credential" "storage" {
  project_id = var.project_id
  branch_id  = var.branch_id
  name       = "swiftdrop-gke"
  scopes     = ["storage:read", "storage:write"]

  lifecycle {
    prevent_destroy = true
  }
}
