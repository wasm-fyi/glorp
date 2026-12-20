#include "policies.hpp"

namespace rego {

namespace {

static const char kDataJson[] = R"JSON({
  "blocked_cidrs": [
    "198.51.100.0/24",
    "203.0.113.0/24",
    "192.0.2.0/24"
  ],
  "tenants": {
    "acme": {
      "status": "active",
      "plan": "enterprise",
      "regions": ["us-east", "us-west", "eu-west"],
      "max_payload_kb": 1024,
      "cidrs": ["10.10.0.0/16", "172.16.0.0/12"]
    },
    "globex": {
      "status": "active",
      "plan": "growth",
      "regions": ["us-east", "ap-south"],
      "max_payload_kb": 256,
      "cidrs": ["10.20.0.0/16", "10.30.0.0/16"]
    },
    "initech": {
      "status": "suspended",
      "plan": "starter",
      "regions": ["us-west"],
      "max_payload_kb": 64,
      "cidrs": ["10.40.0.0/16"]
    },
    "umbrella": {
      "status": "active",
      "plan": "enterprise",
      "regions": ["eu-west", "ap-northeast"],
      "max_payload_kb": 2048,
      "cidrs": ["10.50.0.0/16", "172.20.0.0/16"]
    }
  },
  "users": {
    "alice":   { "roles": ["superadmin", "iam_admin"], "clearance": 5, "tenant": "acme" },
    "bob":     { "roles": ["payments_ops", "billing_reader"], "clearance": 3, "tenant": "acme" },
    "carol":   { "roles": ["deploy_bot", "telemetry_writer"], "clearance": 3, "tenant": "globex" },
    "dave":    { "roles": ["billing_reader", "auditor"], "clearance": 2, "tenant": "globex" },
    "eve":     { "roles": ["readonly"], "clearance": 1, "tenant": "initech" },
    "frank":   { "roles": ["webhook_mgr", "deploy_bot"], "clearance": 4, "tenant": "umbrella" },
    "grace":   { "roles": ["iam_admin", "auditor"], "clearance": 4, "tenant": "umbrella" },
    "heidi":   { "roles": ["payments_ops", "webhook_mgr"], "clearance": 3, "tenant": "acme" }
  },
  "roles": {
    "superadmin": {
      "grants": [
        { "service": "payments",    "methods": ["GET", "POST", "PUT", "DELETE"], "path_glob": "/v2/**" },
        { "service": "iam",         "methods": ["GET", "POST", "PUT", "DELETE"], "path_glob": "/v2/**" },
        { "service": "deployments", "methods": ["GET", "POST", "PUT", "DELETE"], "path_glob": "/v2/**" },
        { "service": "billing",     "methods": ["GET", "POST"],                  "path_glob": "/v2/**" },
        { "service": "webhooks",    "methods": ["GET", "POST", "DELETE"],        "path_glob": "/v2/**" },
        { "service": "telemetry",   "methods": ["GET", "POST"],                  "path_glob": "/v2/**" }
      ]
    },
    "payments_ops": {
      "grants": [
        { "service": "payments", "methods": ["GET", "POST", "PUT"], "path_glob": "/v2/charges/*" },
        { "service": "payments", "methods": ["GET", "POST"],        "path_glob": "/v2/refunds/*" },
        { "service": "billing",  "methods": ["GET"],                "path_glob": "/v2/invoices/*" }
      ]
    },
    "billing_reader": {
      "grants": [
        { "service": "billing",   "methods": ["GET"], "path_glob": "/v2/invoices/*" },
        { "service": "telemetry", "methods": ["GET"], "path_glob": "/v2/usage/*" }
      ]
    },
    "deploy_bot": {
      "grants": [
        { "service": "deployments", "methods": ["GET", "POST", "PUT"], "path_glob": "/v2/releases/*" },
        { "service": "telemetry",   "methods": ["GET", "POST"],        "path_glob": "/v2/events/*" }
      ]
    },
    "iam_admin": {
      "grants": [
        { "service": "iam",     "methods": ["GET", "POST", "PUT", "DELETE"], "path_glob": "/v2/roles/*" },
        { "service": "iam",     "methods": ["GET", "POST"],                  "path_glob": "/v2/tokens/*" }
      ]
    },
    "auditor": {
      "grants": [
        { "service": "telemetry", "methods": ["GET"], "path_glob": "/v2/**" },
        { "service": "iam",       "methods": ["GET"], "path_glob": "/v2/roles/*" },
        { "service": "payments",  "methods": ["GET"], "path_glob": "/v2/charges/*" }
      ]
    },
    "webhook_mgr": {
      "grants": [
        { "service": "webhooks", "methods": ["GET", "POST", "DELETE"], "path_glob": "/v2/hooks/*" }
      ]
    },
    "telemetry_writer": {
      "grants": [
        { "service": "telemetry", "methods": ["POST"], "path_glob": "/v2/events/*" }
      ]
    },
    "readonly": {
      "grants": [
        { "service": "telemetry", "methods": ["GET"], "path_glob": "/v2/health" }
      ]
    }
  }
})JSON";

static const char kPolicyRego[] = R"REGO(
package authz.edge

default allow := false

# --- Helper Virtual Documents ---

tenant_active if {
    t := data.tenants[input.tenant]
    t.status == "active"
}

in_blocked_cidr if {
    some cidr in data.blocked_cidrs
    net.cidr_contains(cidr, input.source_ip)
}

in_tenant_cidr if {
    t := data.tenants[input.tenant]
    some cidr in t.cidrs
    net.cidr_contains(cidr, input.source_ip)
}

user_roles contains role if {
    u := data.users[input.subject]
    u.tenant == input.tenant
    some role in u.roles
}

is_superadmin if {
    "superadmin" in user_roles
}

has_rbac_grant if {
    some role in user_roles
    some grant in data.roles[role].grants
    {"service": svc, "methods": methods, "path_glob": pat} = grant
    svc == input.service
    input.method in methods
    glob.match(pat, ["/"], input.raw_path)
}

# --- Deny Rules (Indexed by input.service / input.env / input.method) ---

deny contains "blocked_source_cidr" if {
    in_blocked_cidr
}

deny contains "tenant_suspended" if {
    not tenant_active
}

deny contains "path_traversal_detected" if {
    regex.match("\\.\\.", input.raw_path)
}

deny contains "payload_too_large" if {
    t := data.tenants[input.tenant]
    input.payload_kb > t.max_payload_kb
}

deny contains "region_not_allowed" if {
    t := data.tenants[input.tenant]
    not input.region in t.regions
}

deny contains "payments_prod_requires_mtls" if {
    input.service == "payments"
    input.env == "prod"
    input.auth.scheme != "mtls"
}

deny contains "payments_post_missing_idempotency" if {
    input.service == "payments"
    input.method == "POST"
    not input.headers["idempotency-key"]
}

deny contains "payments_outside_tenant_cidr" if {
    input.service == "payments"
    input.env == "prod"
    not in_tenant_cidr
}

deny contains "iam_delete_low_clearance" if {
    input.service == "iam"
    input.method == "DELETE"
    u := data.users[input.subject]
    u.clearance < 4
}

deny contains "iam_prod_requires_verified_mfa" if {
    input.service == "iam"
    input.env == "prod"
    input.auth.mfa != true
}

deny contains "deployments_prod_delete_blocked" if {
    input.service == "deployments"
    input.env == "prod"
    input.method == "DELETE"
    not is_superadmin
}

deny contains "webhooks_insecure_target" if {
    input.service == "webhooks"
    input.method == "POST"
    not startswith(input.headers["x-hook-target"], "https://")
}

deny contains "billing_write_not_enterprise" if {
    input.service == "billing"
    input.method == "POST"
    t := data.tenants[input.tenant]
    t.plan != "enterprise"
}

deny contains "telemetry_unknown_api_version" if {
    input.service == "telemetry"
    input.path[0] != "v2"
}

# --- Indexed Allow Rules (Multi-level RuleTrie over service/method/env/auth) ---

allow if {
    input.service == "telemetry"
    input.method == "GET"
    input.raw_path == "/v2/health"
    count(deny) == 0
}

allow if {
    input.service == "payments"
    input.method == "POST"
    input.env == "prod"
    input.auth.scheme == "mtls"
    count(deny) == 0
    has_rbac_grant
    "payments:write" in input.auth.scopes
}

allow if {
    input.service == "payments"
    input.method == "GET"
    input.env == "prod"
    count(deny) == 0
    has_rbac_grant
    "payments:read" in input.auth.scopes
}

allow if {
    input.service == "payments"
    input.env == "staging"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "billing"
    input.method == "GET"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "billing"
    input.method == "POST"
    input.auth.scheme == "mtls"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "iam"
    input.method == "GET"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "iam"
    input.method == "POST"
    input.auth.mfa == true
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "iam"
    input.method == "DELETE"
    input.auth.mfa == true
    count(deny) == 0
    has_rbac_grant
    "iam:admin" in input.auth.scopes
}

allow if {
    input.service == "deployments"
    input.method == "POST"
    input.env == "prod"
    input.auth.scheme == "mtls"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "deployments"
    input.env == "staging"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "deployments"
    input.method == "GET"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "webhooks"
    input.method == "POST"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "webhooks"
    input.method == "GET"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "webhooks"
    input.method == "DELETE"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "telemetry"
    input.method == "POST"
    count(deny) == 0
    has_rbac_grant
}

allow if {
    input.service == "telemetry"
    input.method == "GET"
    count(deny) == 0
    has_rbac_grant
}

# --- Obligations (Partial Set) ---

obligations contains "audit:pci_dss" if {
    input.service == "payments"
    input.env == "prod"
}

obligations contains "audit:iam_mutation" if {
    input.service == "iam"
    input.method != "GET"
}

obligations contains "redact:pii_fields" if {
    input.service == "billing"
    not is_superadmin
}

obligations contains "notify:secops" if {
    count(deny) > 0
}

obligations contains msg if {
    input.service == "deployments"
    input.env == "prod"
    msg := sprintf("change_log:%s:%s", [input.tenant, input.subject])
}

# --- Response Headers (Partial Object) ---

response_headers["x-tenant-plan"] := plan if {
    t := data.tenants[input.tenant]
    plan := t.plan
}

response_headers["x-policy-decision"] := "allow" if {
    allow
}

response_headers["x-policy-decision"] := "deny" if {
    not allow
}

response_headers["x-cache-control"] := "private, max-age=60" if {
    input.method == "GET"
    input.service == "billing"
    allow
}

response_headers["x-cache-control"] := "no-store" if {
    input.service == "payments"
}
)REGO";

} // namespace

StrView get_data_json() { return StrView::from_cstr(kDataJson); }
StrView get_policy_rego() { return StrView::from_cstr(kPolicyRego); }

Vec<StrView> generate_request_inputs(Arena &arena, uint32_t count) {
    static const char *kServices[6] = {"payments", "billing", "iam", "deployments", "webhooks", "telemetry"};
    static const char *kMethods[4]  = {"GET", "POST", "PUT", "DELETE"};
    static const char *kEnvs[2]     = {"prod", "staging"};
    static const char *kUsers[8]    = {"alice", "bob", "carol", "dave", "eve", "frank", "grace", "heidi"};
    static const char *kUserTenants[8] = {"acme", "acme", "globex", "globex", "initech", "umbrella", "umbrella", "acme"};
    static const char *kTenantIps[8] = {
        "10.10.4.12", "10.10.8.44", "10.20.1.9", "10.30.7.7",
        "10.40.2.3",  "10.50.9.1",  "172.20.3.5", "172.16.9.8"
    };
    static const char *kTenantRegions[8] = {
        "us-east", "eu-west", "us-east", "ap-south",
        "us-west", "eu-west", "ap-northeast", "us-west"
    };
    static const char *kServicePaths[6][3] = {
        {"/v2/charges/ch_910", "/v2/refunds/rf_204", "/v2/charges/ch_771"},
        {"/v2/invoices/inv_12", "/v2/invoices/inv_88", "/v2/invoices/inv_99"},
        {"/v2/roles/admin", "/v2/tokens/tok_55", "/v2/roles/viewer"},
        {"/v2/releases/rel_40", "/v2/releases/rel_41", "/v2/releases/rel_42"},
        {"/v2/hooks/hk_10", "/v2/hooks/hk_22", "/v2/hooks/hk_33"},
        {"/v2/events/ev_1", "/v2/usage/u_9", "/v2/health"}
    };

    Vec<StrView> out;
    out.reserve(count);
    uint64_t rng = 0x5245474F54524945ULL;

    for (uint32_t i = 0; i < count; ++i) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);

        uint32_t ui = static_cast<uint32_t>(r1 % 8);
        uint32_t si = static_cast<uint32_t>((r1 >> 8) % 6);
        uint32_t mi = static_cast<uint32_t>((r1 >> 16) % 4);
        uint32_t ei = static_cast<uint32_t>((r1 >> 24) % 2);
        uint32_t pi = static_cast<uint32_t>((r1 >> 32) % 3);

        bool blocked_ip = (r2 % 17 == 0);
        bool bad_region = (r2 % 19 == 1);
        bool path_trav  = (r2 % 23 == 2);
        bool big_payload = (r2 % 21 == 3);
        bool has_mtls   = ((r2 >> 8) % 3 != 0);
        bool has_mfa    = ((r2 >> 12) % 4 != 0);
        bool has_idem   = ((r2 >> 16) % 5 != 0);
        bool https_hook = ((r2 >> 20) % 5 != 0);

        const char *svc = kServices[si];
        const char *method = kMethods[mi];
        const char *env = kEnvs[ei];
        const char *user = kUsers[ui];
        const char *tenant = kUserTenants[ui];
        const char *ip = blocked_ip ? "198.51.100.77" : kTenantIps[ui];
        const char *region = bad_region ? "sa-east" : kTenantRegions[ui];
        const char *raw_path = path_trav ? "/v2/charges/../../etc/passwd" : kServicePaths[si][pi];
        uint32_t payload_kb = big_payload ? 4096 : static_cast<uint32_t>(4 + (r2 % 120));

        StrBuf b;
        b.append("{\"service\":\"");
        b.append(svc);
        b.append("\",\"method\":\"");
        b.append(method);
        b.append("\",\"env\":\"");
        b.append(env);
        b.append("\",\"subject\":\"");
        b.append(user);
        b.append("\",\"tenant\":\"");
        b.append(tenant);
        b.append("\",\"region\":\"");
        b.append(region);
        b.append("\",\"source_ip\":\"");
        b.append(ip);
        b.append("\",\"payload_kb\":");
        b.append_u64(payload_kb);
        b.append(",\"raw_path\":\"");
        b.append(raw_path);
        b.append("\",\"path\":[\"");
        b.append((si == 5 && (r2 % 13 == 0)) ? "v1" : "v2");
        b.append("\",\"");
        b.append(svc);
        b.append("\"],\"auth\":{\"scheme\":\"");
        b.append(has_mtls ? "mtls" : "jwt");
        b.append("\",\"mfa\":");
        b.append(has_mfa ? "true" : "false");
        b.append(",\"scopes\":[\"payments:read\"");
        if ((r2 >> 24) % 3 != 0) b.append(",\"payments:write\"");
        if (ui == 0 || ui == 6) b.append(",\"iam:admin\"");
        b.append("]},\"headers\":{\"x-request-id\":\"req-");
        b.append_u64(i);
        b.push('"');
        if (has_idem) {
            b.append(",\"idempotency-key\":\"idem-");
            b.append_u64(i * 13 + 7);
            b.push('"');
        }
        b.append(",\"x-hook-target\":\"");
        b.append(https_hook ? "https://hooks.customer.io/cb" : "http://insecure.local/cb");
        b.append("\"}}");

        out.push(b.copy_into(arena));
    }
    return out;
}

} // namespace rego
