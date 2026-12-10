# Unit tests for the policies:  conftest verify -p policies/opa
package main

import rego.v1

bad_deploy := {
	"kind": "Deployment",
	"metadata": {"name": "bad"},
	"spec": {"template": {"spec": {"containers": [{"name": "c", "image": "nginx:latest"}]}}},
}

test_latest_tag_denied if {
	some msg in deny with input as bad_deploy
	contains(msg, ":latest")
}

test_missing_limits_denied if {
	some msg in deny with input as bad_deploy
	contains(msg, "memory limit")
}

test_root_pod_denied if {
	some msg in deny with input as bad_deploy
	contains(msg, "runAsNonRoot")
}
