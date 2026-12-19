pub(all) struct GatewaySpec {
  router : RouteTrie
  registry : Map[String, Schema]
  schemes : Map[String, SecurityScheme]
}

fn sec_oauth(scopes : Array[String]) -> SecurityRequirement {
  { terms: [{ scheme_name: "oauth2", required_scopes: scopes }] }
}

fn sec_apikey_hdr() -> SecurityRequirement {
  { terms: [{ scheme_name: "apiKeyHdr", required_scopes: [] }] }
}

fn sec_mtls_oauth(scopes : Array[String]) -> SecurityRequirement {
  {
    terms: [
      { scheme_name: "mtls", required_scopes: [] },
      { scheme_name: "oauth2", required_scopes: scopes },
    ],
  }
}

pub fn build_openapi31_spec() -> GatewaySpec {
  let registry : Map[String, Schema] = Map::new()

  // Reusable Component Schemas ($ref targets)
  registry.set("Uuid", schema_string(format=FmtUuid))
  registry.set("Email", schema_string(format=FmtEmail))
  registry.set("Hostname", schema_string(format=FmtHostname))
  registry.set("IsoDateTime", schema_string(format=FmtDateTime))

  registry.set(
    "PortMapping",
    schema_object(
      [
        { name: "port", schema: schema_int(min=1, max=65535) },
        {
          name: "protocol",
          schema: schema_string(enum_strs=["tcp", "udp", "quic"]),
        },
        { name: "public", schema: schema_bool() },
      ],
      ["port", "protocol"],
    ),
  )

  // Discriminated union members for DeploySource
  registry.set(
    "GitSource",
    schema_object(
      [
        { name: "kind", schema: schema_string(const_str="git") },
        { name: "repoUri", schema: schema_string(format=FmtUri) },
        { name: "branch", schema: schema_string(min_len=1, max_len=64) },
        { name: "commitSha", schema: schema_string(min_len=7, max_len=40) },
      ],
      ["kind", "repoUri", "branch"],
    ),
  )

  registry.set(
    "ContainerSource",
    schema_object(
      [
        { name: "kind", schema: schema_string(const_str="container") },
        { name: "image", schema: schema_string(min_len=5, max_len=128) },
        { name: "digest", schema: schema_string(min_len=10, max_len=96) },
      ],
      ["kind", "image"],
    ),
  )

  registry.set(
    "TarballSource",
    schema_object(
      [
        { name: "kind", schema: schema_string(const_str="tarball") },
        { name: "url", schema: schema_string(format=FmtUri) },
        { name: "sha256", schema: schema_string(min_len=16, max_len=64) },
      ],
      ["kind", "url", "sha256"],
    ),
  )

  registry.set(
    "DeploySource",
    {
      ..Schema::empty(),
      type_mask: ty_object,
      disc_prop: "kind",
      disc_map: [
        { tag: "git", ref_name: "GitSource" },
        { tag: "container", ref_name: "ContainerSource" },
        { tag: "tarball", ref_name: "TarballSource" },
      ],
    },
  )

  registry.set(
    "CreateDeploymentReq",
    schema_object(
      [
        { name: "name", schema: schema_string(min_len=3, max_len=48) },
        {
          name: "env",
          schema: schema_string(enum_strs=["prod", "staging", "preview"]),
        },
        { name: "replicas", schema: schema_int(min=1, max=128) },
        { name: "cpuMillis", schema: schema_int(min=50, max=32000, multiple_of=50.0) },
        { name: "source", schema: schema_ref("DeploySource") },
        {
          name: "ports",
          schema: schema_array(
            schema_ref("PortMapping"),
            min_items=1,
            max_items=8,
            unique_items=true,
          ),
        },
        {
          name: "regions",
          schema: schema_array(
            schema_string(enum_strs=["us-east", "us-west", "eu-west", "ap-south"]),
            min_items=1,
            max_items=4,
            unique_items=true,
          ),
        },
        { name: "canaryNote", schema: schema_string(max_len=120, nullable=true) },
      ],
      ["name", "env", "replicas", "source", "ports", "regions"],
    ),
  )

  registry.set(
    "WebhookReq",
    schema_object(
      [
        { name: "targetUrl", schema: schema_string(format=FmtUri) },
        { name: "contactEmail", schema: schema_string(format=FmtEmail) },
        {
          name: "events",
          schema: schema_array(
            schema_string(enum_strs=["deploy.ok", "deploy.fail", "invoice.paid", "secret.rotated"]),
            min_items=1,
            max_items=4,
            unique_items=true,
          ),
        },
        { name: "timeoutMs", schema: schema_int(min=500, max=30000, multiple_of=100.0) },
        { name: "active", schema: schema_bool() },
      ],
      ["targetUrl", "contactEmail", "events"],
    ),
  )

  registry.set(
    "BatchEventItem",
    schema_object(
      [
        { name: "eventId", schema: schema_ref("Uuid") },
        { name: "timestamp", schema: schema_ref("IsoDateTime") },
        { name: "sourceIp", schema: schema_string(format=FmtIpv4) },
        { name: "latencyMs", schema: schema_number(min=0.0, max=60000.0) },
        { name: "statusCode", schema: schema_int(min=100, max=599) },
      ],
      ["eventId", "timestamp", "sourceIp", "latencyMs", "statusCode"],
    ),
  )

  registry.set(
    "BatchEventsReq",
    schema_object(
      [
        { name: "batchId", schema: schema_ref("Uuid") },
        {
          name: "events",
          schema: schema_array(
            schema_ref("BatchEventItem"),
            min_items=1,
            max_items=32,
          ),
        },
      ],
      ["batchId", "events"],
    ),
  )

  registry.set(
    "SecretUpsertReq",
    schema_object(
      [
        { name: "key", schema: schema_string(min_len=2, max_len=64) },
        { name: "ciphertext", schema: schema_string(min_len=12, max_len=2048) },
        { name: "expiresAt", schema: schema_string(format=FmtDateTime, nullable=true) },
        { name: "version", schema: schema_int(min=1, max=9999) },
      ],
      ["key", "ciphertext", "version"],
    ),
  )

  // Security Schemes
  let schemes : Map[String, SecurityScheme] = Map::new()
  schemes.set("oauth2", { name: "oauth2", kind: OAuth2Bearer })
  schemes.set("apiKeyHdr", { name: "apiKeyHdr", kind: ApiKeyHeader("X-Api-Key") })
  schemes.set("apiKeyQry", { name: "apiKeyQry", kind: ApiKeyQuery("api_key") })
  schemes.set("sessionCk", { name: "sessionCk", kind: ApiKeyCookie("glorp_session") })
  schemes.set("mtls", { name: "mtls", kind: MutualTls })

  // Route Trie
  let router = RouteTrie::new()

  // 1. Public health endpoint
  router.add_route("/v1/health", {
    op_id: "getHealth",
    method_: Get,
    params: [],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [],
  })

  // 2. Orgs list & get
  router.add_route("/v1/orgs", {
    op_id: "listOrgs",
    method_: Get,
    params: [
      {
        name: "limit",
        location: Query,
        required: false,
        style: Form,
        explode: true,
        schema: schema_int(min=1, max=100),
      },
      {
        name: "active",
        location: Query,
        required: false,
        style: Form,
        explode: true,
        schema: schema_bool(),
      },
      {
        name: "X-Request-Id",
        location: Header,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_ref("Uuid"),
      },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_oauth(["orgs:read"]), sec_apikey_hdr()],
  })

  // 3. Create deployment (complex nested discriminated body + path/header/cookie params + mTLS+OAuth2)
  router.add_route("/v1/orgs/{orgId}/projects/{projectId}/deployments", {
    op_id: "createDeployment",
    method_: Post,
    params: [
      {
        name: "orgId",
        location: Path,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_ref("Uuid"),
      },
      {
        name: "projectId",
        location: Path,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_string(min_len=3, max_len=32),
      },
      {
        name: "dryRun",
        location: Query,
        required: false,
        style: Form,
        explode: true,
        schema: schema_bool(),
      },
      {
        name: "X-Idempotency-Key",
        location: Header,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_string(min_len=8, max_len=64),
      },
      {
        name: "pref_region",
        location: Cookie,
        required: false,
        style: Form,
        explode: true,
        schema: schema_string(enum_strs=["us-east", "us-west", "eu-west", "ap-south"]),
      },
    ],
    body_required: true,
    body_media_types: ["application/json", "application/vnd.glorp.v1+json"],
    body_schema: Some(schema_ref("CreateDeploymentReq")),
    security: [sec_mtls_oauth(["deploy:write"])],
  })

  // 4. List deployments with deepObject filter & pipeDelimited statuses
  router.add_route("/v1/orgs/{orgId}/projects/{projectId}/deployments", {
    op_id: "listDeployments",
    method_: Get,
    params: [
      {
        name: "orgId",
        location: Path,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_ref("Uuid"),
      },
      {
        name: "projectId",
        location: Path,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_string(min_len=3, max_len=32),
      },
      {
        name: "status",
        location: Query,
        required: false,
        style: PipeDelimited,
        explode: false,
        schema: schema_array(
          schema_string(enum_strs=["queued", "building", "live", "failed"]),
          min_items=1,
          max_items=4,
          unique_items=true,
        ),
      },
      {
        name: "filter",
        location: Query,
        required: false,
        style: DeepObject,
        explode: true,
        schema: schema_object(
          [
            { name: "env", schema: schema_string(enum_strs=["prod", "staging", "preview"]) },
            { name: "minReplicas", schema: schema_int(min=1, max=128) },
          ],
          [],
        ),
      },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_oauth(["deploy:read"]), sec_apikey_hdr()],
  })

  // 5. Get/Delete single deployment
  router.add_route("/v1/orgs/{orgId}/projects/{projectId}/deployments/{deployId}", {
    op_id: "getDeployment",
    method_: Get,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "projectId", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=3, max_len=32) },
      { name: "deployId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_oauth(["deploy:read"])],
  })

  router.add_route("/v1/orgs/{orgId}/projects/{projectId}/deployments/{deployId}", {
    op_id: "deleteDeployment",
    method_: Delete,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "projectId", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=3, max_len=32) },
      { name: "deployId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "force", location: Query, required: false, style: Form, explode: true, schema: schema_bool() },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_mtls_oauth(["deploy:delete"])],
  })

  // 6. Static priority route under same prefix (tests static > param trie precedence!)
  router.add_route("/v1/orgs/{orgId}/projects/{projectId}/deployments/latest", {
    op_id: "getLatestDeployment",
    method_: Get,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "projectId", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=3, max_len=32) },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_oauth(["deploy:read"]), sec_apikey_hdr()],
  })

  // 7. Webhooks create
  router.add_route("/v1/orgs/{orgId}/webhooks", {
    op_id: "createWebhook",
    method_: Post,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
    ],
    body_required: true,
    body_media_types: ["application/json"],
    body_schema: Some(schema_ref("WebhookReq")),
    security: [sec_oauth(["webhooks:write"])],
  })

  // 8. Telemetry Batch Events ingest
  router.add_route("/v1/telemetry/events:batch", {
    op_id: "ingestBatchEvents",
    method_: Post,
    params: [
      {
        name: "X-Edge-Pop",
        location: Header,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_string(min_len=3, max_len=16),
      },
      {
        name: "tags",
        location: Query,
        required: false,
        style: Form,
        explode: true,
        schema: schema_array(schema_string(min_len=2, max_len=24), max_items=6),
      },
    ],
    body_required: true,
    body_media_types: ["application/json"],
    body_schema: Some(schema_ref("BatchEventsReq")),
    security: [sec_apikey_hdr(), sec_oauth(["telemetry:write"])],
  })

  // 9. Compound path segment route: /v1/assets/{bucket}/{file}.{ext}
  router.add_route("/v1/assets/{bucket}/{file}.{ext}", {
    op_id: "getAssetObject",
    method_: Get,
    params: [
      { name: "bucket", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=3, max_len=32) },
      { name: "file", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=1, max_len=64) },
      {
        name: "ext",
        location: Path,
        required: true,
        style: Simple,
        explode: false,
        schema: schema_string(enum_strs=["wasm", "json", "js", "css", "png"]),
      },
      {
        name: "version",
        location: Query,
        required: false,
        style: Form,
        explode: true,
        schema: schema_int(min=1, max=9999),
      },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [
      sec_oauth(["assets:read"]),
      { terms: [{ scheme_name: "apiKeyQry", required_scopes: [] }] },
    ],
  })

  // 10. Secrets PUT with cookie session OR mTLS+OAuth2
  router.add_route("/v1/orgs/{orgId}/secrets/{secretKey}", {
    op_id: "upsertSecret",
    method_: Put,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "secretKey", location: Path, required: true, style: Simple, explode: false, schema: schema_string(min_len=2, max_len=48) },
    ],
    body_required: true,
    body_media_types: ["application/json"],
    body_schema: Some(schema_ref("SecretUpsertReq")),
    security: [
      sec_mtls_oauth(["secrets:write"]),
      { terms: [{ scheme_name: "sessionCk", required_scopes: [] }] },
    ],
  })

  // 11. Billing invoices query with date format & comma-delimited header
  router.add_route("/v1/orgs/{orgId}/invoices", {
    op_id: "listInvoices",
    method_: Get,
    params: [
      { name: "orgId", location: Path, required: true, style: Simple, explode: false, schema: schema_ref("Uuid") },
      { name: "since", location: Query, required: true, style: Form, explode: true, schema: schema_string(format=FmtDate) },
      { name: "maxAmount", location: Query, required: false, style: Form, explode: true, schema: schema_number(min=0.0, max=1000000.0) },
      {
        name: "X-Currencies",
        location: Header,
        required: false,
        style: Simple,
        explode: false,
        schema: schema_array(schema_string(enum_strs=["USD", "EUR", "GBP", "JPY"]), min_items=1, max_items=4),
      },
    ],
    body_required: false,
    body_media_types: [],
    body_schema: None,
    security: [sec_oauth(["billing:read"])],
  })

  { router, registry, schemes }
}

fn make_uuid(n : Int) -> String {
  let hex = "0123456789abcdef"
  let buf = StringBuilder::new(size_hint=40)
  let mut x = (n.to_uint64() + 1UL) * 0x9E3779B97F4A7C15UL
  for i = 0; i < 36; i = i + 1 {
    if i == 8 || i == 13 || i == 18 || i == 23 {
      buf.write_char('-')
    } else {
      x = x ^ (x << 13)
      x = x ^ (x >> 7)
      x = x ^ (x << 17)
      let idx = (x & 15UL).to_int()
      buf.write_char(hex.code_unit_at(idx).to_int().unsafe_to_char())
    }
  }
  buf.to_string()
}

pub fn generate_traffic() -> Array[HttpRequest] {
  let reqs : Array[HttpRequest] = []
  let org_a = make_uuid(10)
  let org_b = make_uuid(20)
  let dep_a = make_uuid(30)
  let req_u = make_uuid(40)

  for i = 0; i < 240; i = i + 1 {
    let kind = i % 15
    let uid = make_uuid(100 + i)
    if kind == 0 {
      // Valid POST /deployments with GitSource discriminator
      reqs.push({
        method_: Post,
        raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments",
        raw_query: "dryRun=false",
        headers: [
          { name: "Authorization", value: "Bearer glorp.usr42.deploy:write,deploy:read" },
          { name: "X-SSL-Client-DN", value: "CN=deploy-bot.glorp.internal" },
          { name: "X-Idempotency-Key", value: "idem-deploy-000" + i.to_string() },
          { name: "Content-Type", value: "application/json; charset=utf-8" },
          { name: "Cookie", value: "pref_region=us-west; theme=dark" },
        ],
        body: "{\"name\":\"edge-proxy\",\"env\":\"prod\",\"replicas\":4,\"cpuMillis\":250,\"source\":{\"kind\":\"git\",\"repoUri\":\"https://github.com/wasm-fyi/glorp\",\"branch\":\"main\",\"commitSha\":\"a1b2c3d4e5\"},\"ports\":[{\"port\":443,\"protocol\":\"quic\",\"public\":true},{\"port\":8080,\"protocol\":\"tcp\",\"public\":false}],\"regions\":[\"us-east\",\"eu-west\"],\"canaryNote\":null}",
        expected_status: 200,
      })
    } else if kind == 1 {
      // Valid POST /deployments with ContainerSource discriminator
      reqs.push({
        method_: Post,
        raw_path: "/v1/orgs/" + org_b + "/projects/api-core/deployments",
        raw_query: "dryRun=true",
        headers: [
          { name: "Authorization", value: "Bearer glorp.bot99.admin:all" },
          { name: "X-SSL-Client-DN", value: "CN=ci-runner.glorp.internal" },
          { name: "X-Idempotency-Key", value: "idem-ctr-000" + i.to_string() },
          { name: "Content-Type", value: "application/vnd.glorp.v1+json" },
        ],
        body: "{\"name\":\"api-worker\",\"env\":\"staging\",\"replicas\":2,\"cpuMillis\":500,\"source\":{\"kind\":\"container\",\"image\":\"ghcr.io/glorp/worker:3.1\",\"digest\":\"sha256:abcdef0123456789\"},\"ports\":[{\"port\":8443,\"protocol\":\"tcp\"}],\"regions\":[\"us-west\"]}",
        expected_status: 200,
      })
    } else if kind == 2 {
      // Valid GET /deployments with pipeDelimited + deepObject query coercion
      reqs.push({
        method_: Get,
        raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments",
        raw_query: "status=live|building&filter[env]=prod&filter[minReplicas]=2",
        headers: [{ name: "X-Api-Key", value: "gk_live_9988776655443322" }],
        body: "",
        expected_status: 200,
      })
    } else if kind == 3 {
      // Valid GET /deployments/latest (static route beats {deployId} UUID param!)
      reqs.push({
        method_: Get,
        raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments/latest",
        raw_query: "",
        headers: [{ name: "Authorization", value: "Bearer glorp.usr10.deploy:read" }],
        body: "",
        expected_status: 200,
      })
    } else if kind == 4 {
      // Valid GET compound asset route /v1/assets/{bucket}/{file}.{ext}
      reqs.push({
        method_: Get,
        raw_path: "/v1/assets/edge-bundles/router.v2.wasm",
        raw_query: "version=14&api_key=gk_live_assetkey01234567",
        headers: [],
        body: "",
        expected_status: 200,
      })
    } else if kind == 5 {
      // Valid POST /telemetry/events:batch with exploded array tags + @json.parse multi-item array
      reqs.push({
        method_: Post,
        raw_path: "/v1/telemetry/events:batch",
        raw_query: "tags=edge&tags=prod&tags=v2",
        headers: [
          { name: "X-Api-Key", value: "gk_live_telemetry0987654" },
          { name: "X-Edge-Pop", value: "sjc01" },
          { name: "Content-Type", value: "application/json" },
        ],
        body: "{\"batchId\":\"" + uid + "\",\"events\":[{\"eventId\":\"" + req_u + "\",\"timestamp\":\"2026-12-18T18:30:00Z\",\"sourceIp\":\"10.42.8.1\",\"latencyMs\":12.5,\"statusCode\":200},{\"eventId\":\"" + dep_a + "\",\"timestamp\":\"2026-12-18T18:30:01.250Z\",\"sourceIp\":\"172.16.0.44\",\"latencyMs\":4.25,\"statusCode\":201}]}",
        expected_status: 200,
      })
    } else if kind == 6 {
      // Valid PUT /secrets via cookie auth
      reqs.push({
        method_: Put,
        raw_path: "/v1/orgs/" + org_b + "/secrets/STRIPE_SIGNING_KEY",
        raw_query: "",
        headers: [
          { name: "Cookie", value: "glorp_session=sess_abc123456789; locale=en" },
          { name: "Content-Type", value: "application/json" },
        ],
        body: "{\"key\":\"STRIPE_SIGNING_KEY\",\"ciphertext\":\"enc_v2_99aabbccddeeff001122\",\"expiresAt\":\"2027-01-01T00:00:00Z\",\"version\":3}",
        expected_status: 200,
      })
    } else if kind == 7 {
      // Valid GET /invoices with date format + comma-delimited header array
      reqs.push({
        method_: Get,
        raw_path: "/v1/orgs/" + org_a + "/invoices",
        raw_query: "since=2026-01-15&maxAmount=25000.5",
        headers: [
          { name: "Authorization", value: "Bearer glorp.fin01.billing:read" },
          { name: "X-Currencies", value: "USD, EUR" },
        ],
        body: "",
        expected_status: 200,
      })
    } else if kind == 8 {
      // 404 Not Found: unknown route
      reqs.push({
        method_: Get,
        raw_path: "/v1/orgs/" + org_a + "/unknown-resource/42",
        raw_query: "",
        headers: [{ name: "X-Api-Key", value: "gk_live_9988776655443322" }],
        body: "",
        expected_status: 404,
      })
    } else if kind == 9 {
      // 405 Method Not Allowed: PATCH on /v1/orgs/{orgId}/webhooks
      reqs.push({
        method_: Patch,
        raw_path: "/v1/orgs/" + org_a + "/webhooks",
        raw_query: "",
        headers: [{ name: "Authorization", value: "Bearer glorp.usr1.webhooks:write" }],
        body: "{}",
        expected_status: 405,
      })
    } else if kind == 10 {
      // 401 Unauthorized: missing/bad credentials on /v1/orgs/{orgId}/webhooks
      reqs.push({
        method_: Post,
        raw_path: "/v1/orgs/" + org_a + "/webhooks",
        raw_query: "",
        headers: [
          { name: "Authorization", value: "Basic invalid" },
          { name: "Content-Type", value: "application/json" },
        ],
        body: "{\"targetUrl\":\"https://hooks.example.com/cb\",\"contactEmail\":\"ops@example.com\",\"events\":[\"deploy.ok\"]}",
        expected_status: 401,
      })
    } else if kind == 11 {
      // 403 Forbidden: valid OAuth2 token + mTLS, but missing deploy:delete scope!
      reqs.push({
        method_: Delete,
        raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments/" + dep_a,
        raw_query: "force=true",
        headers: [
          { name: "Authorization", value: "Bearer glorp.usr42.deploy:read" },
          { name: "X-SSL-Client-DN", value: "CN=viewer.glorp.internal" },
        ],
        body: "",
        expected_status: 403,
      })
    } else if kind == 12 {
      // 415 Unsupported Media Type: text/plain body sent to JSON endpoint
      reqs.push({
        method_: Post,
        raw_path: "/v1/orgs/" + org_a + "/webhooks",
        raw_query: "",
        headers: [
          { name: "Authorization", value: "Bearer glorp.usr42.webhooks:write" },
          { name: "Content-Type", value: "text/plain" },
        ],
        body: "not json",
        expected_status: 415,
      })
    } else if kind == 13 {
      // 400 Bad Request: non-integer query param coercion failure or malformed JSON
      if i % 2 == 0 {
        reqs.push({
          method_: Get,
          raw_path: "/v1/orgs",
          raw_query: "limit=notAnInt",
          headers: [
            { name: "X-Api-Key", value: "gk_live_9988776655443322" },
            { name: "X-Request-Id", value: req_u },
          ],
          body: "",
          expected_status: 400,
        })
      } else {
        reqs.push({
          method_: Post,
          raw_path: "/v1/orgs/" + org_a + "/webhooks",
          raw_query: "",
          headers: [
            { name: "Authorization", value: "Bearer glorp.usr42.webhooks:write" },
            { name: "Content-Type", value: "application/json" },
          ],
          body: "{\"targetUrl\":\"https://hooks.example.com\", broken_json",
          expected_status: 400,
        })
      }
    } else {
      // 422 Unprocessable Entity: schema constraint violations (discriminator, uniqueItems, format, enum)
      if i % 3 == 0 {
        // Duplicate port objects violating uniqueItems
        reqs.push({
          method_: Post,
          raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments",
          raw_query: "",
          headers: [
            { name: "Authorization", value: "Bearer glorp.usr42.deploy:write" },
            { name: "X-SSL-Client-DN", value: "CN=deploy-bot.glorp.internal" },
            { name: "X-Idempotency-Key", value: "idem-dup-000" + i.to_string() },
            { name: "Content-Type", value: "application/json" },
          ],
          body: "{\"name\":\"edge-proxy\",\"env\":\"prod\",\"replicas\":2,\"cpuMillis\":100,\"source\":{\"kind\":\"tarball\",\"url\":\"https://cdn.glorp.dev/pkg.tgz\",\"sha256\":\"0123456789abcdef0123\"},\"ports\":[{\"port\":80,\"protocol\":\"tcp\"},{\"port\":80,\"protocol\":\"tcp\"}],\"regions\":[\"us-east\"]}",
          expected_status: 422,
        })
      } else if i % 3 == 1 {
        // Unknown discriminator tag
        reqs.push({
          method_: Post,
          raw_path: "/v1/orgs/" + org_a + "/projects/edge-gw/deployments",
          raw_query: "",
          headers: [
            { name: "Authorization", value: "Bearer glorp.usr42.deploy:write" },
            { name: "X-SSL-Client-DN", value: "CN=deploy-bot.glorp.internal" },
            { name: "X-Idempotency-Key", value: "idem-disc-000" + i.to_string() },
            { name: "Content-Type", value: "application/json" },
          ],
          body: "{\"name\":\"edge-proxy\",\"env\":\"prod\",\"replicas\":2,\"source\":{\"kind\":\"svn\",\"url\":\"https://svn.old/repo\"},\"ports\":[{\"port\":80,\"protocol\":\"tcp\"}],\"regions\":[\"us-east\"]}",
          expected_status: 422,
        })
      } else {
        // Invalid asset extension in compound path segment
        reqs.push({
          method_: Get,
          raw_path: "/v1/assets/edge-bundles/exploit.exe",
          raw_query: "api_key=gk_live_assetkey01234567",
          headers: [],
          body: "",
          expected_status: 422,
        })
      }
    }
  }
  reqs
}
