# Conftest (OPA) policies for Kubernetes manifests.
#   conftest test k8s/ -p policies/opa
#   helm template tasky helm/tasky | conftest test - -p policies/opa
package main

import rego.v1

workload_kinds := {"Deployment", "StatefulSet", "DaemonSet"}

containers contains c if {
	workload_kinds[input.kind]
	some c in input.spec.template.spec.containers
}

deny contains msg if {
	some c in containers
	not c.resources.limits.memory
	msg := sprintf("%s/%s: container '%s' has no memory limit", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	some c in containers
	not c.resources.limits.cpu
	msg := sprintf("%s/%s: container '%s' has no cpu limit", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	some c in containers
	endswith(c.image, ":latest")
	msg := sprintf("%s/%s: container '%s' uses the ':latest' tag", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	some c in containers
	not contains(c.image, ":")
	msg := sprintf("%s/%s: container '%s' image has no tag", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	some c in containers
	c.securityContext.privileged == true
	msg := sprintf("%s/%s: container '%s' is privileged", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	some c in containers
	not c.securityContext.allowPrivilegeEscalation == false
	msg := sprintf("%s/%s: container '%s' must set allowPrivilegeEscalation: false", [input.kind, input.metadata.name, c.name])
}

deny contains msg if {
	workload_kinds[input.kind]
	not input.spec.template.spec.securityContext.runAsNonRoot == true
	msg := sprintf("%s/%s: pod must set securityContext.runAsNonRoot: true", [input.kind, input.metadata.name])
}

warn contains msg if {
	some c in containers
	not c.readinessProbe
	msg := sprintf("%s/%s: container '%s' has no readinessProbe", [input.kind, input.metadata.name, c.name])
}
