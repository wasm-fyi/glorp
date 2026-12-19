use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::policy::{CorsPolicy, CorsRequest, HeaderNameSet};
use crate::trie::OriginAllowlistTrie;

pub fn build_policies() -> Vec<CorsPolicy> {
    let mut policies = Vec::with_capacity(4);

    // Policy 0: Public CDN (wildcard *, no credentials)
    let mut p0_hdr = HeaderNameSet::new(false);
    p0_hdr.insert("Range");
    p0_hdr.insert("If-None-Match");
    policies.push(CorsPolicy {
        origins: OriginAllowlistTrie::new(true),
        allowed_methods: SmallVec::from_slice(&["GET", "HEAD"]),
        allow_any_method: false,
        allowed_headers: p0_hdr,
        exposed_headers: SmallVec::from_slice(&["ETag", "Content-Length"]),
        allow_credentials: false,
        max_age_secs: 86400,
    });

    // Policy 1: Authenticated Edge App (wildcard subdomains + exact console origin, credentials enabled)
    let mut p1_trie = OriginAllowlistTrie::new(false);
    p1_trie.add_pattern("https://*.app.example.com");
    p1_trie.add_pattern("https://console.example.com:8443");
    p1_trie.add_pattern("http://localhost:*");
    let mut p1_hdr = HeaderNameSet::new(false);
    p1_hdr.insert("Authorization");
    p1_hdr.insert("Content-Type");
    p1_hdr.insert("X-Request-Id");
    p1_hdr.insert("X-CSRF-Token");
    policies.push(CorsPolicy {
        origins: p1_trie,
        allowed_methods: SmallVec::from_slice(&["GET", "POST", "PUT", "PATCH", "DELETE"]),
        allow_any_method: false,
        allowed_headers: p1_hdr,
        exposed_headers: SmallVec::from_slice(&["X-Trace-Id", "X-RateLimit-Remaining"]),
        allow_credentials: true,
        max_age_secs: 3600,
    });

    // Policy 2: Misconfigured-style allow_any + allow_credentials -> engine MUST echo origin, never '*'
    let mut p2_hdr = HeaderNameSet::new(false);
    p2_hdr.insert("Authorization");
    p2_hdr.insert("Content-Type");
    policies.push(CorsPolicy {
        origins: OriginAllowlistTrie::new(true),
        allowed_methods: SmallVec::from_slice(&["GET", "POST", "DELETE"]),
        allow_any_method: true,
        allowed_headers: p2_hdr,
        exposed_headers: SmallVec::from_slice(&["X-Session-Exp"]),
        allow_credentials: true,
        max_age_secs: 600,
    });

    // Policy 3: Multi-tenant partner allowlist
    let mut p3_trie = OriginAllowlistTrie::new(false);
    p3_trie.add_pattern("https://*.partners.eu.org");
    p3_trie.add_pattern("https://portal.acme.io");
    let mut p3_hdr = HeaderNameSet::new(false);
    p3_hdr.insert("X-Api-Key");
    p3_hdr.insert("Content-Type");
    policies.push(CorsPolicy {
        origins: p3_trie,
        allowed_methods: SmallVec::from_slice(&["GET", "POST"]),
        allow_any_method: false,
        allowed_headers: p3_hdr,
        exposed_headers: SmallVec::new(),
        allow_credentials: false,
        max_age_secs: 1800,
    });

    policies
}

pub const REQUEST_CORPUS: &[CorsRequest<'static>] = &[
    CorsRequest {
        method: "GET",
        origin: None,
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "GET",
        origin: Some("https://us-east.app.example.com"),
        acrm: None,
        acrh: None,
        actual_headers: &[("Accept", "application/json"), ("Accept-Language", "en-US,en;q=0.9")],
    },
    CorsRequest {
        method: "POST",
        origin: Some("https://edge.v2.app.example.com"),
        acrm: None,
        acrh: None,
        actual_headers: &[("Content-Type", "text/plain; charset=utf-8")],
    },
    CorsRequest {
        method: "POST",
        origin: Some("https://console.example.com:8443"),
        acrm: None,
        acrh: None,
        actual_headers: &[("Content-Type", "application/json"), ("X-Request-Id", "req-99")],
    },
    CorsRequest {
        method: "GET",
        origin: Some("https://evil-app.example.com"),
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "GET",
        origin: Some("https://app.example.com"),
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "GET",
        origin: Some("http://localhost:5173"),
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "GET",
        origin: Some("null"),
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "GET",
        origin: Some("https://app.example.com/evil"),
        acrm: None,
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://us-east.app.example.com"),
        acrm: Some("PUT"),
        acrh: Some("Authorization, Content-Type, X-CSRF-Token"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://us-east.app.example.com"),
        acrm: Some("DELETE"),
        acrh: Some("Authorization, X-Evil-Header"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://us-east.app.example.com"),
        acrm: Some("TRACE"),
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://portal.acme.io"),
        acrm: Some("PATCH"),
        acrh: Some("X-Api-Key"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://billing.partners.eu.org"),
        acrm: Some("POST"),
        acrh: Some("X-Api-Key, Content-Type"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://console.example.com:9443"),
        acrm: Some("GET"),
        acrh: None,
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://cdn-client.org"),
        acrm: Some("GET"),
        acrh: Some("Range, If-None-Match"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "OPTIONS",
        origin: Some("https://cdn-client.org"),
        acrm: Some("POST"),
        acrh: Some("Cookie"),
        actual_headers: &[],
    },
    CorsRequest {
        method: "POST",
        origin: Some("https://portal.acme.io"),
        acrm: None,
        acrh: None,
        actual_headers: &[("Content-Type", "application/x-www-form-urlencoded")],
    },
];
