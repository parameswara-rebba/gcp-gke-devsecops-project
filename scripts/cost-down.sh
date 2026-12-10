#!/usr/bin/env bash
# End-of-day: delete only the expensive, re-creatable parts (cluster, nodes, NAT).
# Registry, KMS key, attestor and Workload Identity stay (they cost cents and some
# cannot be re-created under the same name right away).
# Bring it back tomorrow with:  cd terraform && terraform apply
set -euo pipefail
cd "$(dirname "$0")/../terraform"
terraform destroy \
  -target=google_container_node_pool.spot \
  -target=google_container_cluster.gke \
  -target=google_compute_router_nat.nat \
  -target=google_compute_router.router
