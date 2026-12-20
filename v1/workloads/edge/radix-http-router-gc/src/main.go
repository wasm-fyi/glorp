package main

var gRouter Router

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func fnv1a64Str(h uint64, s string) uint64 {
	for i := 0; i < len(s); i++ {
		h ^= uint64(s[i])
		h *= 1099511628211
	}
	return h
}

func verifyRouterKAT(r *Router) bool {
	var res MatchResult

	// 1. Static override wins over :param sibling (`/users/me` vs `/users/:userId`)
	if !r.Lookup(MethodGET, "/api/v1/users/me", &res) || res.HandlerID != 22 || res.NumParams != 0 {
		return false
	}
	// Backtrack when prefix shares "me" (`/api/v1/users/melissa` -> `:userId = "melissa"`)
	if !r.Lookup(MethodGET, "/api/v1/users/melissa", &res) || res.HandlerID != 24 || res.NumParams != 1 || res.Params[0].Value != "melissa" {
		return false
	}
	// 2. Multi-param + static suffix
	if !r.Lookup(MethodPUT, "/api/v1/orgs/acme/teams/platform/repos/acme/gateway", &res) ||
		res.HandlerID != 52 || res.NumParams != 4 ||
		res.Params[0].Value != "acme" || res.Params[1].Value != "platform" ||
		res.Params[2].Value != "acme" || res.Params[3].Value != "gateway" {
		return false
	}
	// 3. Static `default` and `latest` routes beat `:branch` / `:tag`
	if !r.Lookup(MethodGET, "/api/v1/repos/wasm/glorp/branches/default", &res) || res.HandlerID != 64 {
		return false
	}
	if !r.Lookup(MethodGET, "/api/v1/repos/wasm/glorp/branches/defiant", &res) || res.HandlerID != 65 || res.Params[2].Value != "defiant" {
		return false
	}
	if !r.Lookup(MethodGET, "/api/v1/repos/wasm/glorp/releases/latest", &res) || res.HandlerID != 81 {
		return false
	}
	// 4. Catchall wildcard
	if !r.Lookup(MethodGET, "/api/v1/repos/wasm/glorp/contents/v1/workloads/edge/main.go", &res) ||
		res.HandlerID != 71 || res.NumParams != 3 ||
		res.Params[2].Key != "filepath" || res.Params[2].Value != "v1/workloads/edge/main.go" {
		return false
	}
	// 5. Proxy param + catchall
	if !r.Lookup(MethodPOST, "/proxy/origin-eu/v2/ingest/events", &res) ||
		res.HandlerID != 154 || res.NumParams != 2 ||
		res.Params[0].Value != "origin-eu" || res.Params[1].Value != "v2/ingest/events" {
		return false
	}
	// 6. Schema static override over `:itemId` in v3 routes
	if !r.Lookup(MethodGET, "/api/v3/tenants/t42/queues/schema", &res) || res.HandlerID != 1162 || res.NumParams != 1 {
		return false
	}
	if !r.Lookup(MethodGET, "/api/v3/tenants/t42/queues/schematic-9", &res) || res.HandlerID != 1163 || res.NumParams != 2 || res.Params[1].Value != "schematic-9" {
		return false
	}
	// 7. Method mismatch & 404
	if r.Lookup(MethodDELETE, "/health/live", &res) {
		return false
	}
	if r.Lookup(MethodGET, "/api/v1/nonexistent/path", &res) {
		return false
	}
	return true
}

type QueryCase struct {
	Method Method
	Path   string
}

var gQueries = [...]QueryCase{
	{MethodGET, "/"},
	{MethodGET, "/health"},
	{MethodGET, "/health/live"},
	{MethodGET, "/health/ready"},
	{MethodOPTIONS, "/api/v1/users/me"},
	{MethodPOST, "/api/v1/auth/login"},
	{MethodGET, "/api/v1/auth/providers/github/callback"},
	{MethodGET, "/api/v1/users/me"},
	{MethodGET, "/api/v1/users/u_99481"},
	{MethodGET, "/api/v1/users/mem_01"},
	{MethodPATCH, "/api/v1/users/u_99481"},
	{MethodPUT, "/api/v1/users/u_42/roles/admin"},
	{MethodDELETE, "/api/v1/users/u_42/tokens/tok_88a"},
	{MethodGET, "/api/v1/orgs/cloudflare/teams/edge-net/repos/cloudflare/pingora"},
	{MethodGET, "/api/v1/orgs/cloudflare/billing/invoices/inv_2026_11"},
	{MethodGET, "/api/v1/repos/golang/go/branches/default"},
	{MethodGET, "/api/v1/repos/golang/go/branches/release-branch.go1.26"},
	{MethodPOST, "/api/v1/repos/golang/go/commits/a1b2c3d4/statuses"},
	{MethodGET, "/api/v1/repos/golang/go/contents/src/net/http/server.go"},
	{MethodPUT, "/api/v1/repos/golang/go/pulls/71234/merge"},
	{MethodGET, "/api/v1/repos/golang/go/releases/latest"},
	{MethodGET, "/api/v1/repos/golang/go/releases/tags/go1.26.0"},
	{MethodGET, "/api/v1/repos/golang/go/releases/981/assets/4432"},
	{MethodGET, "/api/v2/namespaces/prod-us-east/pods/ingress-7d9f/log"},
	{MethodPOST, "/api/v2/namespaces/prod-us-east/pods/ingress-7d9f/exec"},
	{MethodPATCH, "/api/v2/namespaces/prod-us-east/deployments/api-gw/scale"},
	{MethodPOST, "/api/v2/nodes/worker-eu-14/drain"},
	{MethodGET, "/edge/zones/z_0192/dns_records"},
	{MethodPUT, "/edge/zones/z_0192/dns_records/rec_8831"},
	{MethodPOST, "/edge/zones/z_0192/purge_cache"},
	{MethodGET, "/edge/zones/z_0192/analytics/colos"},
	{MethodPUT, "/edge/accounts/acc_77/kv/namespaces/sessions/values/sid_9001"},
	{MethodGET, "/edge/accounts/acc_77/r2/buckets/media/objects/2026/12/hero.avif"},
	{MethodHEAD, "/edge/accounts/acc_77/r2/buckets/media/objects/2026/12/hero.avif"},
	{MethodGET, "/assets/css/app.9f12a.css"},
	{MethodGET, "/assets/"},
	{MethodGET, "/docs/workers/runtime-apis/fetch"},
	{MethodGET, "/proxy/pool-sjc/v1/health"},
	{MethodGET, "/api/v3/tenants/acme/alerts/schema"},
	{MethodGET, "/api/v3/tenants/acme/alerts/sch_991"},
	{MethodPOST, "/api/v3/tenants/acme/webhooks/wh_12/actions/redeliver"},
	{MethodDELETE, "/api/v3/tenants/acme/certificates/cert_554"},
	{MethodGET, "/api/v3/tenants/acme/upstreams/up_09"},
	{MethodGET, "/api/v1/unknown/endpoint"},
	{MethodPOST, "/metrics"},
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gRouter.Reset()
	registered := registerAllRoutes(&gRouter)
	if gRouter.errCount != 0 || registered < 250 {
		return 0xDEAD0001
	}
	if !verifyRouterKAT(&gRouter) {
		return 0xDEAD0002
	}

	var h uint64 = 14695981039346656037
	h = fnv1a64U64(h, uint64(registered))
	h = fnv1a64U64(h, uint64(gRouter.numNodes))

	var res MatchResult
	var hits uint64
	var misses uint64

	// Run 80 rounds across all 45 query cases (3,600 radix lookups) plus dynamic v3 queries.
	for round := 0; round < 80; round++ {
		for i := 0; i < len(gQueries); i++ {
			q := gQueries[(i+round)%len(gQueries)]
			if gRouter.Lookup(q.Method, q.Path, &res) {
				hits++
				h = fnv1a64U64(h, uint64(res.HandlerID))
				h = fnv1a64U64(h, uint64(res.NumParams))
				for p := 0; p < res.NumParams; p++ {
					h = fnv1a64Str(h, res.Params[p].Key)
					h = fnv1a64Str(h, res.Params[p].Value)
				}
			} else {
				misses++
				h = fnv1a64U64(h, 0xFFFFFFFF)
			}
		}
		// Dynamic v3 resource queries exercising all 25 resource branches.
		resName := gResourceNames[round%len(gResourceNames)]
		dynPath := "/api/v3/tenants/org_x/" + resName + "/item_77/actions/sync"
		if gRouter.Lookup(MethodPOST, dynPath, &res) {
			hits++
			h = fnv1a64U64(h, uint64(res.HandlerID))
			for p := 0; p < res.NumParams; p++ {
				h = fnv1a64Str(h, res.Params[p].Value)
			}
		} else {
			misses++
		}
	}

	h = fnv1a64U64(h, hits)
	h = fnv1a64U64(h, misses)
	return h
}

func main() {}
