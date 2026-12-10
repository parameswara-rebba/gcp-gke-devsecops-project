variable "project_id" {
  description = "Your GCP project ID"
  type        = string
}

variable "region" {
  description = "Region for the network, registry and KMS key"
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "Zone for the GKE cluster. A zonal cluster's fee is covered by the GKE free tier credit."
  type        = string
  default     = "us-central1-a"
}

variable "name" {
  description = "Prefix for every resource name"
  type        = string
  default     = "tasky"
}

variable "github_repo" {
  description = "GitHub repo allowed to deploy, as owner/name (used by Workload Identity Federation)"
  type        = string
}

variable "authorized_cidr" {
  description = "Your public IP in CIDR form (curl -s ifconfig.me)/32. Only this range can reach the GKE API."
  type        = string
}

variable "node_machine_type" {
  description = "Node size. e2-standard-2 (2 vCPU / 8 GB) fits the app + ArgoCD + Kyverno."
  type        = string
  default     = "e2-standard-2"
}

variable "max_nodes" {
  description = "Upper bound for the node autoscaler (caps your bill)"
  type        = number
  default     = 3
}

variable "binauthz_enforce" {
  description = "false = DRYRUN (only log violations), true = block unsigned images. Start with false."
  type        = bool
  default     = false
}

variable "alert_email" {
  description = "Email for Cloud Monitoring alerts. Leave empty to skip the notification channel."
  type        = string
  default     = ""
}
