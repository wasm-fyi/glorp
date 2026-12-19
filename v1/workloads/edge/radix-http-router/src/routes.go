package main

type RouteDef struct {
	Method  Method
	Path    string
	Handler uint32
}

var gStaticRoutes = [...]RouteDef{
	// Core API & Health
	{MethodGET, "/", 1},
	{MethodGET, "/health", 2},
	{MethodGET, "/health/live", 3},
	{MethodGET, "/health/ready", 4},
	{MethodGET, "/metrics", 5},
	{MethodGET, "/version", 6},
	{MethodOPTIONS, "/api/*corspath", 7},

	// Auth & Identity
	{MethodPOST, "/api/v1/auth/login", 10},
	{MethodPOST, "/api/v1/auth/logout", 11},
	{MethodPOST, "/api/v1/auth/refresh", 12},
	{MethodGET, "/api/v1/auth/session", 13},
	{MethodPOST, "/api/v1/auth/mfa/enroll", 14},
	{MethodPOST, "/api/v1/auth/mfa/verify", 15},
	{MethodDELETE, "/api/v1/auth/mfa/:factorId", 16},
	{MethodGET, "/api/v1/auth/providers", 17},
	{MethodGET, "/api/v1/auth/providers/:provider/callback", 18},

	// Users & Profiles
	{MethodGET, "/api/v1/users", 20},
	{MethodPOST, "/api/v1/users", 21},
	{MethodGET, "/api/v1/users/me", 22},
	{MethodPATCH, "/api/v1/users/me", 23},
	{MethodGET, "/api/v1/users/:userId", 24},
	{MethodPUT, "/api/v1/users/:userId", 25},
	{MethodPATCH, "/api/v1/users/:userId", 26},
	{MethodDELETE, "/api/v1/users/:userId", 27},
	{MethodGET, "/api/v1/users/:userId/roles", 28},
	{MethodPUT, "/api/v1/users/:userId/roles/:roleId", 29},
	{MethodDELETE, "/api/v1/users/:userId/roles/:roleId", 30},
	{MethodGET, "/api/v1/users/:userId/tokens", 31},
	{MethodPOST, "/api/v1/users/:userId/tokens", 32},
	{MethodDELETE, "/api/v1/users/:userId/tokens/:tokenId", 33},

	// Organizations, Teams & Projects
	{MethodGET, "/api/v1/orgs", 40},
	{MethodPOST, "/api/v1/orgs", 41},
	{MethodGET, "/api/v1/orgs/:org", 42},
	{MethodPATCH, "/api/v1/orgs/:org", 43},
	{MethodDELETE, "/api/v1/orgs/:org", 44},
	{MethodGET, "/api/v1/orgs/:org/members", 45},
	{MethodPUT, "/api/v1/orgs/:org/members/:member", 46},
	{MethodDELETE, "/api/v1/orgs/:org/members/:member", 47},
	{MethodGET, "/api/v1/orgs/:org/teams", 48},
	{MethodPOST, "/api/v1/orgs/:org/teams", 49},
	{MethodGET, "/api/v1/orgs/:org/teams/:team", 50},
	{MethodGET, "/api/v1/orgs/:org/teams/:team/repos", 51},
	{MethodPUT, "/api/v1/orgs/:org/teams/:team/repos/:owner/:repo", 52},
	{MethodGET, "/api/v1/orgs/:org/audit-log", 53},
	{MethodGET, "/api/v1/orgs/:org/billing/invoices", 54},
	{MethodGET, "/api/v1/orgs/:org/billing/invoices/:invoiceId", 55},
	{MethodGET, "/api/v1/orgs/:org/billing/usage", 56},

	// Repositories, Branches, Commits, Pulls
	{MethodGET, "/api/v1/repos/:owner/:repo", 60},
	{MethodPATCH, "/api/v1/repos/:owner/:repo", 61},
	{MethodDELETE, "/api/v1/repos/:owner/:repo", 62},
	{MethodGET, "/api/v1/repos/:owner/:repo/branches", 63},
	{MethodGET, "/api/v1/repos/:owner/:repo/branches/default", 64},
	{MethodGET, "/api/v1/repos/:owner/:repo/branches/:branch", 65},
	{MethodPUT, "/api/v1/repos/:owner/:repo/branches/:branch/protection", 66},
	{MethodGET, "/api/v1/repos/:owner/:repo/commits", 67},
	{MethodGET, "/api/v1/repos/:owner/:repo/commits/:sha", 68},
	{MethodGET, "/api/v1/repos/:owner/:repo/commits/:sha/statuses", 69},
	{MethodPOST, "/api/v1/repos/:owner/:repo/commits/:sha/statuses", 70},
	{MethodGET, "/api/v1/repos/:owner/:repo/contents/*filepath", 71},
	{MethodPUT, "/api/v1/repos/:owner/:repo/contents/*filepath", 72},
	{MethodGET, "/api/v1/repos/:owner/:repo/pulls", 73},
	{MethodPOST, "/api/v1/repos/:owner/:repo/pulls", 74},
	{MethodGET, "/api/v1/repos/:owner/:repo/pulls/:number", 75},
	{MethodPATCH, "/api/v1/repos/:owner/:repo/pulls/:number", 76},
	{MethodPUT, "/api/v1/repos/:owner/:repo/pulls/:number/merge", 77},
	{MethodGET, "/api/v1/repos/:owner/:repo/pulls/:number/reviews", 78},
	{MethodPOST, "/api/v1/repos/:owner/:repo/pulls/:number/reviews", 79},
	{MethodGET, "/api/v1/repos/:owner/:repo/releases", 80},
	{MethodGET, "/api/v1/repos/:owner/:repo/releases/latest", 81},
	{MethodGET, "/api/v1/repos/:owner/:repo/releases/tags/:tag", 82},
	{MethodGET, "/api/v1/repos/:owner/:repo/releases/:releaseId/assets/:assetId", 83},

	// Kubernetes-style Control Plane (v2)
	{MethodGET, "/api/v2/namespaces", 90},
	{MethodPOST, "/api/v2/namespaces", 91},
	{MethodGET, "/api/v2/namespaces/:ns", 92},
	{MethodDELETE, "/api/v2/namespaces/:ns", 93},
	{MethodGET, "/api/v2/namespaces/:ns/pods", 94},
	{MethodPOST, "/api/v2/namespaces/:ns/pods", 95},
	{MethodGET, "/api/v2/namespaces/:ns/pods/:pod", 96},
	{MethodDELETE, "/api/v2/namespaces/:ns/pods/:pod", 97},
	{MethodGET, "/api/v2/namespaces/:ns/pods/:pod/log", 98},
	{MethodPOST, "/api/v2/namespaces/:ns/pods/:pod/exec", 99},
	{MethodGET, "/api/v2/namespaces/:ns/services", 100},
	{MethodGET, "/api/v2/namespaces/:ns/services/:svc", 101},
	{MethodGET, "/api/v2/namespaces/:ns/deployments", 102},
	{MethodPOST, "/api/v2/namespaces/:ns/deployments", 103},
	{MethodGET, "/api/v2/namespaces/:ns/deployments/:dep", 104},
	{MethodPATCH, "/api/v2/namespaces/:ns/deployments/:dep/scale", 105},
	{MethodGET, "/api/v2/namespaces/:ns/configmaps/:cm", 106},
	{MethodGET, "/api/v2/namespaces/:ns/secrets/:sec", 107},
	{MethodGET, "/api/v2/namespaces/:ns/ingresses/:ing", 108},
	{MethodGET, "/api/v2/nodes", 109},
	{MethodGET, "/api/v2/nodes/:node", 110},
	{MethodPOST, "/api/v2/nodes/:node/cordon", 111},
	{MethodPOST, "/api/v2/nodes/:node/drain", 112},

	// Edge CDN, KV, Workers & DNS
	{MethodGET, "/edge/zones", 120},
	{MethodPOST, "/edge/zones", 121},
	{MethodGET, "/edge/zones/:zoneId", 122},
	{MethodGET, "/edge/zones/:zoneId/dns_records", 123},
	{MethodPOST, "/edge/zones/:zoneId/dns_records", 124},
	{MethodPUT, "/edge/zones/:zoneId/dns_records/:recId", 125},
	{MethodDELETE, "/edge/zones/:zoneId/dns_records/:recId", 126},
	{MethodPOST, "/edge/zones/:zoneId/purge_cache", 127},
	{MethodGET, "/edge/zones/:zoneId/analytics/dashboard", 128},
	{MethodGET, "/edge/zones/:zoneId/analytics/colos", 129},
	{MethodGET, "/edge/zones/:zoneId/firewall/rules", 130},
	{MethodPOST, "/edge/zones/:zoneId/firewall/rules", 131},
	{MethodPUT, "/edge/zones/:zoneId/firewall/rules/:ruleId", 132},
	{MethodGET, "/edge/zones/:zoneId/rate_limits", 133},
	{MethodGET, "/edge/zones/:zoneId/rate_limits/:limitId", 134},
	{MethodGET, "/edge/accounts/:acct/kv/namespaces", 135},
	{MethodGET, "/edge/accounts/:acct/kv/namespaces/:ns/keys", 136},
	{MethodGET, "/edge/accounts/:acct/kv/namespaces/:ns/values/:key", 137},
	{MethodPUT, "/edge/accounts/:acct/kv/namespaces/:ns/values/:key", 138},
	{MethodDELETE, "/edge/accounts/:acct/kv/namespaces/:ns/values/:key", 139},
	{MethodGET, "/edge/accounts/:acct/workers/scripts", 140},
	{MethodPUT, "/edge/accounts/:acct/workers/scripts/:script", 141},
	{MethodGET, "/edge/accounts/:acct/workers/scripts/:script/tail", 142},
	{MethodGET, "/edge/accounts/:acct/r2/buckets/:bucket/objects/*objkey", 143},
	{MethodPUT, "/edge/accounts/:acct/r2/buckets/:bucket/objects/*objkey", 144},
	{MethodHEAD, "/edge/accounts/:acct/r2/buckets/:bucket/objects/*objkey", 145},

	// Static CDN & Catchall Fallbacks
	{MethodGET, "/assets/*filepath", 150},
	{MethodHEAD, "/assets/*filepath", 151},
	{MethodGET, "/docs/*docpath", 152},
	{MethodGET, "/proxy/:upstream/*rest", 153},
	{MethodPOST, "/proxy/:upstream/*rest", 154},
}

// Programmatically expand additional REST resource routes to exceed 220 total routes.
var gResourceNames = [...]string{
	"alerts", "backups", "certificates", "dashboards", "endpoints",
	"filters", "gateways", "hooks", "indexes", "jobs",
	"keys", "listeners", "monitors", "networks", "origins",
	"policies", "queues", "routes", "snapshots", "targets",
	"upstreams", "vaults", "webhooks", "xforms", "zones_meta",
}

func registerAllRoutes(r *Router) uint32 {
	var registered uint32
	for i := 0; i < len(gStaticRoutes); i++ {
		rt := gStaticRoutes[i]
		if r.AddRoute(rt.Method, rt.Path, rt.Handler) {
			registered++
		}
	}
	for i := 0; i < len(gResourceNames); i++ {
		res := gResourceNames[i]
		base := uint32(1000 + i*10)
		pList := "/api/v3/tenants/:tenant/" + res
		pItem := pList + "/:itemId"
		pAction := pItem + "/actions/:action"
		pSpec := "/api/v3/tenants/:tenant/" + res + "/schema"
		if r.AddRoute(MethodGET, pList, base+0) {
			registered++
		}
		if r.AddRoute(MethodPOST, pList, base+1) {
			registered++
		}
		if r.AddRoute(MethodGET, pSpec, base+2) {
			registered++
		}
		if r.AddRoute(MethodGET, pItem, base+3) {
			registered++
		}
		if r.AddRoute(MethodPUT, pItem, base+4) {
			registered++
		}
		if r.AddRoute(MethodDELETE, pItem, base+5) {
			registered++
		}
		if r.AddRoute(MethodPOST, pAction, base+6) {
			registered++
		}
	}
	return registered
}
