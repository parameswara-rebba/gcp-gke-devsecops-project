# Least-privilege service account for the nodes (instead of the default Compute SA, which is Editor).
resource "google_service_account" "nodes" {
  account_id   = "${var.name}-gke-nodes"
  display_name = "GKE node service account"
}

resource "google_project_iam_member" "nodes" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/stackdriver.resourceMetadata.writer",
    "roles/autoscaling.metricsWriter",
    "roles/artifactregistry.reader",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.nodes.email}"
}

resource "google_container_cluster" "gke" {
  name     = "${var.name}-gke"
  location = var.zone # zonal = cheapest; free tier credit covers one zonal cluster fee

  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.gke.id

  # We manage our own node pool below.
  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = false # practice cluster: allow terraform destroy

  release_channel {
    channel = "REGULAR"
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = "172.16.0.0/28"
  }

  master_authorized_networks_config {
    cidr_blocks {
      cidr_block   = var.authorized_cidr
      display_name = "my-ip"
    }
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  # SECURITY GATE (runtime): only attested images can run (policy in binauthz.tf).
  binary_authorization {
    evaluation_mode = "PROJECT_SINGLETON_POLICY_ENFORCE"
  }

  # Google Cloud Managed Service for Prometheus scrapes PodMonitoring resources.
  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus {
      enabled = true
    }
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  datapath_provider = "ADVANCED_DATAPATH" # Dataplane V2: NetworkPolicy built in

  addons_config {
    http_load_balancing {
      disabled = false # needed for the optional GKE Ingress
    }
  }


  depends_on = [google_project_service.apis]
}

resource "google_container_node_pool" "spot" {
  name     = "spot-pool"
  cluster  = google_container_cluster.gke.id
  location = var.zone

  initial_node_count = 2
  autoscaling {
    min_node_count = 1
    max_node_count = var.max_nodes
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = var.node_machine_type
    spot            = true # 60-91% cheaper; nodes can be reclaimed, which is fine for practice
    disk_size_gb    = 30
    disk_type       = "pd-standard"
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    workload_metadata_config {
      mode = "GKE_METADATA" # pods use Workload Identity, never the node's credentials
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    labels = {
      env = "practice"
    }
  }
}
