# Keyless CI auth: GitHub Actions trades its OIDC token for short-lived Google credentials.
# No JSON service-account key is ever created or stored in GitHub.

resource "google_service_account" "ci" {
  account_id   = "${var.name}-ci"
  display_name = "CI (GitHub Actions + Cloud Build) pushes and attests images"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-oidc"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }
  # Only YOUR repo can use this provider.
  attribute_condition = "assertion.repository == '${var.github_repo}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account_iam_member" "github_impersonation" {
  service_account_id = google_service_account.ci.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repo}"
}

# What CI may do: push images, and sign attestations with the KMS key.
resource "google_artifact_registry_repository_iam_member" "ci_push" {
  location   = google_artifact_registry_repository.tasky.location
  repository = google_artifact_registry_repository.tasky.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_kms_crypto_key_iam_member" "ci_sign" {
  crypto_key_id = google_kms_crypto_key.attestor.id
  role          = "roles/cloudkms.signerVerifier"
  member        = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_binary_authorization_attestor_iam_member" "ci_view" {
  attestor = google_binary_authorization_attestor.ci.name
  role     = "roles/binaryauthorization.attestorsViewer"
  member   = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_project_iam_member" "ci_project" {
  for_each = toset([
    "roles/containeranalysis.notes.attacher",
    "roles/containeranalysis.occurrences.editor",
    "roles/logging.logWriter", # Cloud Build logs
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.ci.email}"
}

# Cloud Build runs as the same SA (set in cloudbuild/cloudbuild.yaml), so it needs no extra power.

# Secret for the optional SonarQube/SonarCloud gate in Cloud Build. Terraform creates only the
# empty secret; add the value yourself so the token never lands in Terraform state:
#   printf '%s' "<token or 'disabled'>" | gcloud secrets versions add sonar-token --data-file=-
resource "google_secret_manager_secret" "sonar_token" {
  secret_id = "sonar-token"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_iam_member" "ci_sonar" {
  secret_id = google_secret_manager_secret.sonar_token.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.ci.email}"
}
