locals {
  loki_bucket = "${var.project_id}-loki-logs"
}

resource "google_storage_bucket" "loki" {
  name          = local.loki_bucket
  location      = var.region
  force_destroy = true

  storage_class = "STANDARD"

  lifecycle_rule {
    condition {
      age = 90
    }
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
  }

  lifecycle_rule {
    condition {
      age = 365
    }
    action {
      type = "Delete"
    }
  }

  uniform_bucket_level_access = true
}

resource "google_artifact_registry_repository" "main" {
  location      = var.region
  repository_id = var.cluster_name
  format        = "DOCKER"
  description   = "Container images for the security monitoring lab"
}
