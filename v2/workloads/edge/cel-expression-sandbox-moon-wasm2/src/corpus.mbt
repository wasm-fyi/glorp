// Realistic Envoy RBAC/JWT/Routing & Kubernetes ValidatingAdmissionPolicy CEL rules
// plus deterministic typed WasmGC request/object corpus generator

priv struct RuleSpec {
  id : String
  domain : String
  expr : String
}

fn get_policy_rules() -> Array[RuleSpec] {
  [
    // === Envoy HTTP / RBAC / JWT / CIDR / Rate-Limit Policies ===
    {
      id: "envoy-mtls-spiffe-authz",
      domain: "envoy",
      expr: "source.tls && source.spiffe_id.startsWith('spiffe://prod.mesh/ns/') && request.method in ['GET', 'POST', 'PUT'] && !(source.asn in blocked_asns)",
    },
    {
      id: "envoy-jwt-audience-and-expiry",
      domain: "envoy",
      expr: "has(request.auth) && request.auth.issuer == 'https://idp.edge.internal' && 'api.payments' in request.auth.audiences && request.auth.exp > now + duration('2m')",
    },
    {
      id: "envoy-jwt-scope-all-or-admin",
      domain: "envoy",
      expr: "request.auth.scopes.exists(s, s == 'admin:write') || (request.method == 'GET' && ['read:orders', 'read:metrics'].exists(req_s, req_s in request.auth.scopes))",
    },
    {
      id: "envoy-cidr-allowlist-with-xff",
      domain: "envoy",
      expr: "allowed_cidrs.exists(c, cidrContains(c, source.address)) && (!has(request.headers.x_forwarded_for) || !request.headers['x_forwarded_for'].contains('198.51.100.'))",
    },
    {
      id: "envoy-api-version-path-regex",
      domain: "envoy",
      expr: "request.path.matches(r'^/api/v[1-3]/orders/[a-z0-9]+$|^/api/v[1-3]/payments/[a-z0-9]+$|^/api/v[1-3]/inventory/[a-z0-9]+$') && request.headers['content_type'].lowerAscii().startsWith('application/json')",
    },
    {
      id: "envoy-canary-traffic-guard",
      domain: "envoy",
      expr: "route.canary_weight <= 0.25 && double(route.current_rps) / double(route.rate_limit) < 0.85 && request.timeout <= duration('5s')",
    },
    {
      id: "envoy-shortcircuit-error-absorb-or",
      domain: "envoy",
      // Tests CEL commutative error absorption: missing header or div-by-zero absorbed when left/right is true
      expr: "request.headers['x_bypass_token'] == 'edge-super-99' || (source.tls && request.body_size <= 65536) || (100 / (route.rate_limit - route.rate_limit) == 1)",
    },
    {
      id: "envoy-shortcircuit-error-absorb-and",
      domain: "envoy",
      // Tests false && <NoSuchKey> absorbing error cleanly
      expr: "(request.scheme == 'https' && request.protocol == 'HTTP/3') && request.headers['x_optional_sig'].startsWith('v2:')",
    },
    {
      id: "envoy-header-sanitization-map",
      domain: "envoy",
      expr: "size(route.tags.filter(t, t.startsWith('tier:') || t == 'pci')) >= 1 && request.host.endsWith('.edge.example.com') && request.body_size < 1048576",
    },
    {
      id: "envoy-business-hours-rate-policy",
      domain: "envoy",
      expr: "(now.getHours() >= 8 && now.getHours() <= 20) ? (route.current_rps * 100 / route.rate_limit <= 80) : (route.current_rps * 100 / route.rate_limit <= 95)",
    },
    {
      id: "envoy-verdict-struct-build",
      domain: "envoy",
      expr: "PolicyVerdict{ allowed: source.tls && request.auth.exp > now, reason: request.method + ':' + request.path.split('/')[2], score: size(request.auth.scopes) * 10 + (source.tls ? 50 : 0) }",
    },
    {
      id: "envoy-missing-claim-trap",
      domain: "envoy",
      // Deliberately raises NoSuchKey on requests missing 'tenant_tier' claim unless 'admin:write' scope present
      expr: "request.auth.claims['tenant_tier'] == 'enterprise' && request.headers['x_tenant_id'].trim().size() > 3",
    },
    // === Kubernetes ValidatingAdmissionPolicy CEL Rules ===
    {
      id: "k8s-pod-security-restricted",
      domain: "k8s",
      expr: "!object.spec.hostNetwork && !object.spec.hostPID && object.spec.containers.all(c, !c.securityContext.privileged && c.securityContext.runAsNonRoot && c.securityContext.runAsUser >= 1000 && !c.securityContext.allowPrivilegeEscalation)",
    },
    {
      id: "k8s-trusted-image-registry",
      domain: "k8s",
      expr: "object.spec.containers.all(c, allowed_registries.exists(r, c.image.startsWith(r)) && !c.image.endsWith(':latest') && c.image.contains(':'))",
    },
    {
      id: "k8s-container-resource-ratio",
      domain: "k8s",
      expr: "object.spec.containers.all(c, c.requests.cpu_millis > 0 && c.limits.cpu_millis <= c.requests.cpu_millis * 4 && c.limits.memory_mib <= c.requests.memory_mib * 2 && c.limits.memory_mib <= 4096)",
    },
    {
      id: "k8s-init-containers-readonly-fs",
      domain: "k8s",
      expr: "object.spec.initContainers.all(ic, ic.securityContext.readOnlyRootFilesystem && 'ALL' in ic.securityContext.capabilities_drop)",
    },
    {
      id: "k8s-namespace-labels-and-owner",
      domain: "k8s",
      expr: "!(request.namespace in restricted_namespaces) || (has(object.metadata.labels.team) && has(object.metadata.labels.cost_center) && object.metadata.labels['env'] in ['prod', 'staging'])",
    },
    {
      id: "k8s-replica-scale-guard",
      domain: "k8s",
      expr: "request.operation != 'UPDATE' || (object.spec.replicas >= 2 && object.spec.replicas <= oldObject.spec.replicas * 3 + 2)",
    },
    {
      id: "k8s-semver-annotation-min",
      domain: "k8s",
      expr: "has(object.metadata.annotations.policy_version) && semverCompare(object.metadata.annotations['policy_version'], 'v1.24.0') >= 0",
    },
    {
      id: "k8s-forbidden-secret-env-vars",
      domain: "k8s",
      expr: "!object.spec.containers.exists(c, c.env.exists(k, k.upperAscii().contains('SECRET') || k.upperAscii().contains('PASSWORD')))",
    },
    {
      id: "k8s-service-account-hardening",
      domain: "k8s",
      expr: "object.spec.serviceAccountName != 'default' && !object.spec.automountServiceAccountToken && object.spec.containers.exists_one(c, c.name == 'app')",
    },
    {
      id: "k8s-ingress-tls-and-cidr",
      domain: "k8s",
      expr: "size(object.tls_hosts) > 0 && object.tls_hosts.all(h, h.matches(r'^[a-z0-9-]+\\.prod\\.k8s\\.io$')) && object.allowed_cidrs.all(c, !cidrContains(c, '0.0.0.0'))",
    },
    {
      id: "k8s-container-port-map-filter",
      domain: "k8s",
      expr: "size(object.spec.containers.map(c, c.ports.filter(p, p < 1024)).filter(ps, size(ps) > 0)) == 0",
    },
    {
      id: "k8s-rbac-user-or-trap",
      domain: "k8s",
      // Tests error trap on missing annotation when user is not cluster-admin, absorbed by || when cluster-admin
      expr: "'system:masters' in request.userInfo.groups || (object.metadata.annotations['approved_by'].startsWith('sec-') && !request.dryRun)",
    },
  ]
}

// Deterministic xorshift64* PRNG for synthesizing rich Envoy & Kubernetes contexts
priv struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state = x
  x * 2685821657736338717UL
}

fn Rng::next_int(self : Rng, bound : Int) -> Int {
  (self.next_u64() % bound.to_uint64()).to_int()
}

fn mk_str_list(items : Array[String]) -> CelVal {
  let out : Array[CelVal] = []
  for i = 0; i < items.length(); i = i + 1 {
    out.push(VString(items[i]))
  }
  VList(out)
}

fn mk_int_list(items : Array[Int64]) -> CelVal {
  let out : Array[CelVal] = []
  for i = 0; i < items.length(); i = i + 1 {
    out.push(VInt(items[i]))
  }
  VList(out)
}

fn build_envoy_env(rng : Rng, idx : Int) -> CelEnv {
  let methods = ["GET", "POST", "PUT", "DELETE", "PATCH"]
  let paths = [
    "/api/v1/orders/ord9921",
    "/api/v2/payments/pay4410",
    "/api/v3/inventory/sku882",
    "/api/v1/orders/Bad_Upper",
    "/internal/debug/pprof",
    "/api/v2/payments/tx77231",
  ]
  let hosts = ["api.edge.example.com", "pay.edge.example.com", "rogue.external.net"]
  let protocols = ["HTTP/3", "HTTP/2", "HTTP/1.1"]
  let spiffes = [
    "spiffe://prod.mesh/ns/checkout/sa/frontend",
    "spiffe://prod.mesh/ns/payments/sa/gateway",
    "spiffe://staging.mesh/ns/dev/sa/tester",
  ]
  let ips = [
    "10.24.18.9",
    "10.100.4.21",
    "172.16.42.7",
    "192.168.5.12",
    "203.0.113.88",
  ]
  let asns : Array[Int64] = [13335L, 15169L, 16509L, 64512L, 64513L]

  let base_ts : Int64 = 1766000000L + (idx % 24).to_int64() * 3600L

  let headers = @hashmap.new(capacity=8)
  headers.set(
    "content_type",
    VString(if idx % 5 == 0 { "text/plain" } else { "Application/JSON; charset=utf-8" }),
  )
  headers.set("x_tenant_id", VString(if idx % 4 == 0 { "  ac  " } else { " tenant-acme-01 " }))
  if idx % 3 != 0 {
    headers.set(
      "x_forwarded_for",
      VString(if idx % 6 == 1 { "198.51.100.44, 10.0.0.1" } else { "10.24.0.5" }),
    )
  }
  if idx % 7 == 0 {
    headers.set("x_bypass_token", VString("edge-super-99"))
  }
  if idx % 5 == 2 {
    headers.set("x_optional_sig", VString("v2:hmac-sha256-deadbeef"))
  }

  let claims = @hashmap.new(capacity=4)
  if idx % 3 != 2 {
    claims.set("tenant_tier", VString(if idx % 2 == 0 { "enterprise" } else { "standard" }))
  }
  claims.set("mfa", cel_bool(idx % 2 == 0))

  let scopes = if idx % 4 == 0 {
    mk_str_list(["admin:write", "read:orders"])
  } else if idx % 4 == 1 {
    mk_str_list(["read:orders", "read:metrics"])
  } else if idx % 4 == 2 {
    mk_str_list(["read:profile"])
  } else {
    mk_str_list(["read:metrics", "write:carts"])
  }

  let auth_fields = @hashmap.new(capacity=8)
  auth_fields.set("principal", VString("svc-caller-" + (idx % 11).to_string()))
  auth_fields.set(
    "issuer",
    VString(if idx % 6 == 0 { "https://untrusted.idp" } else { "https://idp.edge.internal" }),
  )
  auth_fields.set(
    "audiences",
    mk_str_list(if idx % 5 == 0 { ["api.public"] } else { ["api.payments", "api.orders"] }),
  )
  auth_fields.set("claims", VMap(claims))
  let exp_delta : Int64 = if idx % 5 == 0 { -60L } else { 600L }
  auth_fields.set("exp", VTimestamp(base_ts + exp_delta))
  auth_fields.set("scopes", scopes)

  let req_fields = @hashmap.new(capacity=12)
  req_fields.set("method", VString(methods[rng.next_int(methods.length())]))
  req_fields.set("path", VString(paths[rng.next_int(paths.length())]))
  req_fields.set("host", VString(hosts[rng.next_int(hosts.length())]))
  req_fields.set("scheme", VString(if idx % 4 == 0 { "http" } else { "https" }))
  req_fields.set("protocol", VString(protocols[rng.next_int(protocols.length())]))
  req_fields.set("headers", VMap(headers))
  req_fields.set("body_size", VInt((rng.next_int(120000) + 256).to_int64()))
  req_fields.set("time", VTimestamp(base_ts))
  req_fields.set("timeout", VDuration((rng.next_int(7000) + 500).to_int64()))
  req_fields.set("auth", VMessage("EnvoyAuth", auth_fields))

  let src_fields = @hashmap.new(capacity=8)
  src_fields.set("address", VString(ips[rng.next_int(ips.length())]))
  src_fields.set("port", VInt((10000 + rng.next_int(50000)).to_int64()))
  src_fields.set("tls", cel_bool(idx % 5 != 0))
  src_fields.set("sni", VString("api.edge.example.com"))
  src_fields.set("spiffe_id", VString(spiffes[rng.next_int(spiffes.length())]))
  src_fields.set("asn", VInt(asns[rng.next_int(asns.length())]))

  let dst_fields = @hashmap.new(capacity=8)
  dst_fields.set("address", VString("10.24.0.10"))
  dst_fields.set("port", VInt(8443L))
  dst_fields.set("tls", cel_bool(true))
  dst_fields.set("sni", VString("payments.svc.local"))
  dst_fields.set("spiffe_id", VString("spiffe://prod.mesh/ns/payments/sa/api"))
  dst_fields.set("asn", VInt(13335L))

  let route_fields = @hashmap.new(capacity=8)
  route_fields.set("cluster", VString("payments-canary-us"))
  let rl = (1000 + rng.next_int(4000)).to_int64()
  let rps = (200 + rng.next_int(4200)).to_int64()
  route_fields.set("rate_limit", VInt(rl))
  route_fields.set("current_rps", VInt(rps))
  route_fields.set("canary_weight", VDouble((rng.next_int(40)).to_double() / 100.0))
  route_fields.set(
    "tags",
    mk_str_list(if idx % 3 == 0 { ["legacy", "edge"] } else { ["tier:gold", "pci", "us-west"] }),
  )

  let root = @hashmap.new(capacity=8)
  root.set("request", VMessage("EnvoyRequest", req_fields))
  root.set("source", VMessage("EnvoyPeer", src_fields))
  root.set("destination", VMessage("EnvoyPeer", dst_fields))
  root.set("route", VMessage("EnvoyRoute", route_fields))
  root.set("now", VTimestamp(base_ts))
  root.set("allowed_cidrs", mk_str_list(["10.0.0.0/8", "172.16.0.0/12"]))
  root.set("blocked_asns", mk_int_list([64512L, 64513L]))
  CelEnv::new(root)
}

fn build_container(
  rng : Rng,
  name : String,
  strict : Bool,
  idx : Int,
) -> CelVal {
  let images = [
    "gcr.io/prod-platform/payments:v2.4.1",
    "registry.internal/edge/proxy:v1.9.3",
    "docker.io/library/nginx:latest",
    "gcr.io/prod-platform/worker:v3.0.2",
  ]
  let sec = @hashmap.new(capacity=8)
  sec.set("privileged", cel_bool(!strict && idx % 4 == 0))
  sec.set("runAsNonRoot", cel_bool(strict || idx % 3 != 0))
  sec.set("runAsUser", VInt(if strict { 10001L } else { (rng.next_int(2000)).to_int64() }))
  sec.set("readOnlyRootFilesystem", cel_bool(strict || idx % 2 == 0))
  sec.set("allowPrivilegeEscalation", cel_bool(!strict && idx % 5 == 0))
  sec.set(
    "capabilities_drop",
    mk_str_list(if strict || idx % 3 != 0 { ["ALL"] } else { ["NET_RAW"] }),
  )

  let req_res = @hashmap.new(capacity=4)
  let cpu_req = (100 + rng.next_int(500)).to_int64()
  let mem_req = (128 + rng.next_int(768)).to_int64()
  req_res.set("cpu_millis", VInt(cpu_req))
  req_res.set("memory_mib", VInt(mem_req))
  req_res.set("ephemeral_mib", VInt(512L))

  let lim_res = @hashmap.new(capacity=4)
  let cpu_mult = if strict { 2L } else { (1 + rng.next_int(6)).to_int64() }
  let mem_mult = if strict { 2L } else { (1 + rng.next_int(4)).to_int64() }
  lim_res.set("cpu_millis", VInt(cpu_req * cpu_mult))
  lim_res.set("memory_mib", VInt(mem_req * mem_mult))
  lim_res.set("ephemeral_mib", VInt(1024L))

  let env_map = @hashmap.new(capacity=4)
  env_map.set("LOG_LEVEL", VString("info"))
  env_map.set("REGION", VString("us-east-1"))
  if !strict && idx % 5 == 1 {
    env_map.set("DB_PASSWORD", VString("plaintext-oops"))
  }

  let ports : Array[Int64] = if strict || idx % 4 != 0 {
    [8080L, 9090L]
  } else {
    [80L, 8443L]
  }

  let c = @hashmap.new(capacity=10)
  c.set("name", VString(name))
  c.set(
    "image",
    VString(if strict { images[idx % 2] } else { images[rng.next_int(images.length())] }),
  )
  c.set("imagePullPolicy", VString("IfNotPresent"))
  c.set("ports", mk_int_list(ports))
  c.set("env", VMap(env_map))
  c.set("securityContext", VMessage("K8sSecurityContext", sec))
  c.set("requests", VMessage("K8sResources", req_res))
  c.set("limits", VMessage("K8sResources", lim_res))
  VMessage("K8sContainer", c)
}

fn build_k8s_env(rng : Rng, idx : Int) -> CelEnv {
  let ops = ["CREATE", "UPDATE", "DELETE"]
  let namespaces = ["payments-prod", "edge-ingress", "staging-api", "kube-system"]
  let versions = ["v1.26.2", "v1.24.0", "v1.21.5", "v2.0.1"]
  let strict = idx % 3 == 0

  let uinfo = @hashmap.new(capacity=4)
  uinfo.set("username", VString("deployer-" + (idx % 7).to_string()))
  uinfo.set(
    "groups",
    mk_str_list(if idx % 4 == 0 { ["system:masters", "sre"] } else { ["developers", "ci-bot"] }),
  )
  uinfo.set("uid", VString("uid-" + idx.to_string()))

  let ns = namespaces[rng.next_int(namespaces.length())]
  let req = @hashmap.new(capacity=8)
  req.set("operation", VString(ops[rng.next_int(ops.length())]))
  req.set("namespace", VString(ns))
  req.set("name", VString("edge-gateway-" + idx.to_string()))
  req.set("kind", VString("Deployment"))
  req.set("dryRun", cel_bool(idx % 9 == 0))
  req.set("userInfo", VMessage("K8sUserInfo", uinfo))

  let labels = @hashmap.new(capacity=4)
  if strict || idx % 2 == 0 {
    labels.set("team", VString("platform-edge"))
    labels.set("cost_center", VString("cc-4020"))
  }
  labels.set("env", VString(if idx % 3 == 2 { "dev" } else { "prod" }))

  let annotations = @hashmap.new(capacity=4)
  if idx % 4 != 3 {
    annotations.set("policy_version", VString(versions[rng.next_int(versions.length())]))
  }
  if idx % 3 != 1 {
    annotations.set("approved_by", VString(if idx % 2 == 0 { "sec-lead-alice" } else { "dev-bob" }))
  }

  let meta = @hashmap.new(capacity=6)
  meta.set("name", VString("edge-gateway-" + idx.to_string()))
  meta.set("namespace", VString(ns))
  meta.set("labels", VMap(labels))
  meta.set("annotations", VMap(annotations))
  meta.set("generation", VInt((idx % 12 + 1).to_int64()))

  let containers : Array[CelVal] = [
    build_container(rng, "app", strict, idx),
    build_container(rng, "envoy-sidecar", strict, idx + 1),
  ]
  let init_containers : Array[CelVal] = [
    build_container(rng, "init-certs", strict, idx + 2),
  ]

  let spec = @hashmap.new(capacity=10)
  let old_rep = (2 + rng.next_int(5)).to_int64()
  let new_rep = if strict { old_rep + 1L } else { (1 + rng.next_int(20)).to_int64() }
  spec.set("replicas", VInt(new_rep))
  spec.set(
    "serviceAccountName",
    VString(if strict || idx % 3 != 0 { "edge-gw-sa" } else { "default" }),
  )
  spec.set("hostNetwork", cel_bool(!strict && idx % 6 == 0))
  spec.set("hostPID", cel_bool(!strict && idx % 8 == 0))
  spec.set("automountServiceAccountToken", cel_bool(!strict && idx % 5 == 0))
  spec.set("priorityClassName", VString("system-cluster-critical"))
  spec.set("containers", VList(containers))
  spec.set("initContainers", VList(init_containers))
  spec.set("tolerations", mk_str_list(["node-role.kubernetes.io/edge"]))

  let obj = @hashmap.new(capacity=8)
  obj.set("apiVersion", VString("apps/v1"))
  obj.set("kind", VString("Deployment"))
  obj.set("metadata", VMessage("K8sObjectMeta", meta))
  obj.set("spec", VMessage("K8sPodSpec", spec))
  obj.set(
    "tls_hosts",
    mk_str_list(
      if strict || idx % 3 != 0 {
        ["api-us.prod.k8s.io", "edge-eu.prod.k8s.io"]
      } else {
        ["bad_host.dev.local"]
      },
    ),
  )
  obj.set(
    "allowed_cidrs",
    mk_str_list(if idx % 5 == 0 { ["0.0.0.0/0"] } else { ["10.20.0.0/16", "172.18.0.0/16"] }),
  )

  let old_spec = @hashmap.new(capacity=4)
  old_spec.set("replicas", VInt(old_rep))
  let old_obj = @hashmap.new(capacity=4)
  old_obj.set("spec", VMessage("K8sPodSpec", old_spec))

  let root = @hashmap.new(capacity=8)
  root.set("request", VMessage("K8sAdmissionRequest", req))
  root.set("object", VMessage("K8sObject", obj))
  root.set("oldObject", VMessage("K8sObject", old_obj))
  root.set("params", VMap(@hashmap.new(capacity=2)))
  root.set(
    "allowed_registries",
    mk_str_list(["gcr.io/prod-platform/", "registry.internal/edge/"]),
  )
  root.set("restricted_namespaces", mk_str_list(["payments-prod", "kube-system"]))
  CelEnv::new(root)
}
