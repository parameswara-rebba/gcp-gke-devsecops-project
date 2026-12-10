output "get_credentials" {
  description = "Run this to point kubectl at the cluster"
  value       = "gcloud container clusters get-credentials ${google_container_cluster.gke.name} --zone ${var.zone} --project ${var.project_id}"
}

output "registry" {
  description = "Image prefix for docker push"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.tasky.repository_id}"
}

output "ci_service_account" {
  description = "GitHub repo variable GCP_CI_SA"
  value       = google_service_account.ci.email
}

output "workload_identity_provider" {
  description = "GitHub repo variable GCP_WIF_PROVIDER"
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "attestor" {
  description = "GitHub repo variable BINAUTHZ_ATTESTOR"
  value       = "projects/${var.project_id}/attestors/${google_binary_authorization_attestor.ci.name}"
}

output "attestor_key_version" {
  description = "GitHub repo variable BINAUTHZ_KEY_VERSION"
  value       = "${google_kms_crypto_key.attestor.id}/cryptoKeyVersions/1"
}

output "project_number" {
  description = "Used in the Cloud Build trigger setup"
  value       = data.google_project.this.number
}
