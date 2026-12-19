export function getRegoCorpus(): StaticArray<string> {
  const m1 = `
package authz.rbac.v2

import rego.v1
import future.keywords.every
import data.roles.bindings as role_bindings

default allow := false

allow if {
  some role in input.subject.roles
  role == "admin"
  not input.subject.suspended
}

allow if {
  input.request.method == "GET"
  some perm in user_permissions
  perm.resource == input.request.path
  every hdr in input.request.required_headers {
    input.request.headers[hdr] != ""
  }
}

user_permissions contains perm if {
  some binding in role_bindings
  binding.user == input.subject.id
  some perm in binding.grants
}

deny_reasons contains msg if {
  input.request.tls_version < 12
  msg := "tls_too_old"
}

effective_caps[k] := v if {
  some k, v in input.claims
  k != "exp"
}
`;

  const m2 = `
package kubernetes.admission.pods

import rego.v1
import future.keywords.every

default valid := true

violations contains msg if {
  some c in input.review.object.spec.containers
  c.securityContext.privileged == true
  msg := sprintf("privileged container %s disallowed", [c.name])
}

trusted_images := { img |
  some c in input.review.object.spec.containers
  startswith(c.image, "ghcr.io/verified/")
  img := c.image
}

port_list := [ p.containerPort |
  some c in input.review.object.spec.containers
  some p in c.ports
  p.containerPort >= 1024
]

label_map := { k: v |
  some k, v in input.review.object.metadata.labels
  not startswith(k, "internal.")
}

all_probes_configured if {
  every c in input.review.object.spec.containers {
    c.readinessProbe.httpGet.port > 0
    c.livenessProbe.initialDelaySeconds >= 5
  }
}

bypass_check if {
  allow with input.subject.role as "breakglass"
} else := false
`;

  const arr = new StaticArray<string>(2);
  arr[0] = m1;
  arr[1] = m2;
  return arr;
}
