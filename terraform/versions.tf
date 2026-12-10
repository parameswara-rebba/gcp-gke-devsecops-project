terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }

  # Remote state in a GCS bucket (created once by scripts/bootstrap.sh).
  # The bucket name is passed at init time so nothing project-specific is committed:
  #   terraform init -backend-config="bucket=<PROJECT_ID>-tfstate"
  backend "gcs" {
    prefix = "tasky/terraform"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}
