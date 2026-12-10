resource "google_artifact_registry_repository" "tasky" {
  repository_id = var.name
  location      = var.region
  format        = "DOCKER"
  description   = "Tasky images built by CI"

  docker_config {
    immutable_tags = true # a tag (git SHA) can never be overwritten
  }

  # Keep storage (and cost) small: keep the 10 newest images, delete untagged ones after a week.
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }
  cleanup_policies {
    id     = "delete-untagged"
    action = "DELETE"
    condition {
      tag_state  = "UNTAGGED"
      older_than = "604800s"
    }
  }

  depends_on = [google_project_service.apis]
}
