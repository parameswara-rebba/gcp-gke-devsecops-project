#!/usr/bin/env bash
# One-time setup before the first `terraform init`:
#   ./scripts/bootstrap.sh <PROJECT_ID> [REGION]
# Sets the gcloud project, enables the APIs Terraform itself needs, and creates the
# versioned GCS bucket that stores Terraform state.
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <PROJECT_ID> [REGION]}"
REGION="${2:-us-central1}"
BUCKET="gs://${PROJECT_ID}-tfstate"

gcloud config set project "$PROJECT_ID"
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com storage.googleapis.com

if ! gcloud storage buckets describe "$BUCKET" >/dev/null 2>&1; then
  gcloud storage buckets create "$BUCKET" --location="$REGION" --uniform-bucket-level-access --public-access-prevention
  gcloud storage buckets update "$BUCKET" --versioning
fi

# Application Default Credentials for Terraform
gcloud auth application-default login
gcloud auth application-default set-quota-project "$PROJECT_ID"

echo
echo "Done. Next:"
echo "  cd terraform && cp terraform.tfvars.example terraform.tfvars   # edit it"
echo "  terraform init -backend-config=\"bucket=${PROJECT_ID}-tfstate\""
