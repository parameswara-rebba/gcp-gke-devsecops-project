# Binary Authorization: CI signs ("attests") every image that passed all gates.
# GKE refuses (or, in dry-run, logs) any image from our registry that has no attestation.

resource "google_kms_key_ring" "binauthz" {
  name       = "${var.name}-binauthz"
  location   = var.region
  depends_on = [google_project_service.apis]
}

resource "google_kms_crypto_key" "attestor" {
  name     = "ci-attestor"
  key_ring = google_kms_key_ring.binauthz.id
  purpose  = "ASYMMETRIC_SIGN"

  version_template {
    algorithm = "EC_SIGN_P256_SHA256"
  }

  lifecycle {
    prevent_destroy = false # practice project; KMS keys are scheduled for deletion, not deleted at once
  }
}

data "google_kms_crypto_key_version" "attestor" {
  crypto_key = google_kms_crypto_key.attestor.id
}

resource "google_container_analysis_note" "attestor" {
  name = "${var.name}-ci-passed"
  attestation_authority {
    hint {
      human_readable_name = "Tasky CI: all security gates passed"
    }
  }
  depends_on = [google_project_service.apis]
}

resource "google_binary_authorization_attestor" "ci" {
  name = "${var.name}-ci-attestor"
  attestation_authority_note {
    note_reference = google_container_analysis_note.attestor.name
    public_keys {
      id = data.google_kms_crypto_key_version.attestor.id
      pkix_public_key {
        public_key_pem      = data.google_kms_crypto_key_version.attestor.public_key[0].pem
        signature_algorithm = data.google_kms_crypto_key_version.attestor.public_key[0].algorithm
      }
    }
  }
}

resource "google_binary_authorization_policy" "policy" {
  # Lets GKE system images (kube-system, GMP, etc.) run without attestation.
  global_policy_evaluation_mode = "ENABLE"

  # Third-party images we use but do not build. Everything else needs our CI attestation.
  dynamic "admission_whitelist_patterns" {
    for_each = [
      "docker.io/library/redis:*",
      "quay.io/argoproj/*",
      "ghcr.io/dexidp/*",
      "public.ecr.aws/docker/library/redis:*",
      "ecr-public.aws.com/docker/library/redis:*",
      "reg.kyverno.io/kyverno/*",
      "ghcr.io/kyverno/*",
      "registry.k8s.io/*",
    ]
    content {
      name_pattern = admission_whitelist_patterns.value
    }
  }

  default_admission_rule {
    evaluation_mode         = "REQUIRE_ATTESTATION"
    enforcement_mode        = var.binauthz_enforce ? "ENFORCED_BLOCK_AND_AUDIT_LOG" : "DRYRUN_AUDIT_LOG_ONLY"
    require_attestations_by = [google_binary_authorization_attestor.ci.name]
  }
}
