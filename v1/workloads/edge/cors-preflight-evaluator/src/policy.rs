use alloc::string::String;
use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::trie::{parse_origin, OriginAllowlistTrie};

pub const VARY_ORIGIN: u8 = 1 << 0;
pub const VARY_ACRM: u8   = 1 << 1;
pub const VARY_ACRH: u8   = 1 << 2;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CorsOutcome {
    NotCors,
    OriginRejected,
    ForbiddenMethod,
    MethodNotAllowed,
    HeaderNotAllowed,
    SimpleAllowed,
    PreflightAllowed,
}

pub struct HeaderNameSet {
    names: SmallVec<[String; 16]>,
    pub allow_any: bool,
}

impl HeaderNameSet {
    pub fn new(allow_any: bool) -> Self {
        Self {
            names: SmallVec::new(),
            allow_any,
        }
    }

    pub fn insert(&mut self, name: &str) {
        let trimmed = name.trim();
        if trimmed == "*" {
            self.allow_any = true;
            return;
        }
        let mut lower = String::with_capacity(trimmed.len());
        for b in trimmed.bytes() {
            lower.push(b.to_ascii_lowercase() as char);
        }
        if !self.contains_lower(&lower) {
            self.names.push(lower);
        }
    }

    fn contains_lower(&self, lower: &str) -> bool {
        self.names.iter().any(|x| x == lower)
    }

    pub fn contains(&self, name: &str) -> bool {
        if self.allow_any {
            return true;
        }
        self.names.iter().any(|x| x.eq_ignore_ascii_case(name))
    }
}

pub struct CorsPolicy {
    pub origins: OriginAllowlistTrie,
    pub allowed_methods: SmallVec<[&'static str; 8]>,
    pub allow_any_method: bool,
    pub allowed_headers: HeaderNameSet,
    pub exposed_headers: SmallVec<[&'static str; 8]>,
    pub allow_credentials: bool,
    pub max_age_secs: u32,
}

pub struct CorsRequest<'a> {
    pub method: &'a str,
    pub origin: Option<&'a str>,
    pub acrm: Option<&'a str>,
    pub acrh: Option<&'a str>,
    pub actual_headers: &'a [(&'a str, &'a str)],
}

#[derive(Debug)]
pub struct CorsDecision {
    pub status: u16,
    pub outcome: CorsOutcome,
    pub acao_is_wildcard: bool,
    pub acao_value: String,
    pub allow_credentials: bool,
    pub max_age: u32,
    pub vary_mask: u8,
    pub exposed_count: u8,
}

pub fn is_forbidden_method(method: &str) -> bool {
    method.eq_ignore_ascii_case("CONNECT")
        || method.eq_ignore_ascii_case("TRACE")
        || method.eq_ignore_ascii_case("TRACK")
}

pub fn is_cors_safelisted_method(method: &str) -> bool {
    method.eq_ignore_ascii_case("GET")
        || method.eq_ignore_ascii_case("HEAD")
        || method.eq_ignore_ascii_case("POST")
}

fn has_unsafe_safelist_bytes(val: &str) -> bool {
    for b in val.bytes() {
        if (b < 0x20 && b != 0x09) || b == 0x7f {
            return true;
        }
        if matches!(b, b'"' | b'(' | b')' | b':' | b'<' | b'>' | b'?' | b'@' | b'[' | b'\\' | b']' | b'{' | b'}') {
            return true;
        }
    }
    false
}

/// Fetch Standard §2.2 CORS-safelisted request-header check
pub fn is_cors_safelisted_header(name: &str, value: &str) -> bool {
    if value.len() > 128 {
        return false;
    }
    if name.eq_ignore_ascii_case("accept") {
        return !has_unsafe_safelist_bytes(value);
    }
    if name.eq_ignore_ascii_case("accept-language") || name.eq_ignore_ascii_case("content-language") {
        return value.bytes().all(|b| {
            b.is_ascii_alphanumeric() || matches!(b, b' ' | b'*' | b',' | b'-' | b'.' | b';' | b'=')
        });
    }
    if name.eq_ignore_ascii_case("content-type") {
        let essence = value.split(';').next().unwrap_or("").trim();
        return essence.eq_ignore_ascii_case("application/x-www-form-urlencoded")
            || essence.eq_ignore_ascii_case("multipart/form-data")
            || essence.eq_ignore_ascii_case("text/plain");
    }
    false
}

impl CorsPolicy {
    fn method_allowed(&self, method: &str) -> bool {
        if is_forbidden_method(method) {
            return false;
        }
        if self.allow_any_method && !self.allow_credentials {
            return true;
        }
        self.allowed_methods
            .iter()
            .any(|m| m.eq_ignore_ascii_case(method))
    }

    fn base_vary(&self, is_preflight: bool, has_acrh: bool) -> u8 {
        let mut mask = 0u8;
        if !self.origins.allow_any || self.allow_credentials {
            mask |= VARY_ORIGIN;
        }
        if is_preflight {
            mask |= VARY_ACRM;
            if has_acrh {
                mask |= VARY_ACRH;
            }
        }
        mask
    }

    pub fn evaluate(&self, req: &CorsRequest<'_>) -> CorsDecision {
        let raw_origin = match req.origin {
            Some(o) => o,
            None => {
                return CorsDecision {
                    status: 200,
                    outcome: CorsOutcome::NotCors,
                    acao_is_wildcard: false,
                    acao_value: String::new(),
                    allow_credentials: false,
                    max_age: 0,
                    vary_mask: self.base_vary(false, false),
                    exposed_count: 0,
                };
            }
        };

        let is_preflight = req.method.eq_ignore_ascii_case("OPTIONS") && req.acrm.is_some();
        let vary_mask = self.base_vary(is_preflight, req.acrh.is_some());

        let parsed_origin = match parse_origin(raw_origin) {
            Some(p) => p,
            None => {
                return CorsDecision {
                    status: if is_preflight { 403 } else { 200 },
                    outcome: CorsOutcome::OriginRejected,
                    acao_is_wildcard: false,
                    acao_value: String::new(),
                    allow_credentials: false,
                    max_age: 0,
                    vary_mask,
                    exposed_count: 0,
                };
            }
        };

        if !self.origins.matches(&parsed_origin) {
            return CorsDecision {
                status: if is_preflight { 403 } else { 200 },
                outcome: CorsOutcome::OriginRejected,
                acao_is_wildcard: false,
                acao_value: String::new(),
                allow_credentials: false,
                max_age: 0,
                vary_mask,
                exposed_count: 0,
            };
        }

        // Per Fetch Spec: when credentials mode is enabled, ACAO MUST NOT be "*"; echo exact Origin.
        let (acao_is_wildcard, acao_value) = if self.origins.allow_any && !self.allow_credentials {
            (true, String::from("*"))
        } else {
            (false, String::from(raw_origin))
        };

        if is_preflight {
            let req_method = req.acrm.unwrap_or("").trim();
            if is_forbidden_method(req_method) {
                return CorsDecision {
                    status: 403,
                    outcome: CorsOutcome::ForbiddenMethod,
                    acao_is_wildcard: false,
                    acao_value: String::new(),
                    allow_credentials: false,
                    max_age: 0,
                    vary_mask,
                    exposed_count: 0,
                };
            }
            if !self.method_allowed(req_method) && !is_cors_safelisted_method(req_method) {
                return CorsDecision {
                    status: 403,
                    outcome: CorsOutcome::MethodNotAllowed,
                    acao_is_wildcard: false,
                    acao_value: String::new(),
                    allow_credentials: false,
                    max_age: 0,
                    vary_mask,
                    exposed_count: 0,
                };
            }

            if let Some(acrh_raw) = req.acrh {
                let mut requested: Vec<&str> = Vec::new();
                for tok in acrh_raw.split(',') {
                    let t = tok.trim();
                    if !t.is_empty() {
                        requested.push(t);
                    }
                }
                for h_name in requested {
                    // Forbidden header names cannot be requested
                    if h_name.eq_ignore_ascii_case("cookie")
                        || h_name.eq_ignore_ascii_case("host")
                        || h_name.eq_ignore_ascii_case("origin")
                        || !self.allowed_headers.contains(h_name)
                    {
                        // Note: authorization is NOT covered by ACAH "*" per Fetch spec
                        return CorsDecision {
                            status: 403,
                            outcome: CorsOutcome::HeaderNotAllowed,
                            acao_is_wildcard: false,
                            acao_value: String::new(),
                            allow_credentials: false,
                            max_age: 0,
                            vary_mask,
                            exposed_count: 0,
                        };
                    }
                    if h_name.eq_ignore_ascii_case("authorization")
                        && self.allowed_headers.allow_any
                        && !self.allowed_headers.contains("authorization")
                    {
                        return CorsDecision {
                            status: 403,
                            outcome: CorsOutcome::HeaderNotAllowed,
                            acao_is_wildcard: false,
                            acao_value: String::new(),
                            allow_credentials: false,
                            max_age: 0,
                            vary_mask,
                            exposed_count: 0,
                        };
                    }
                }
            }

            return CorsDecision {
                status: 204,
                outcome: CorsOutcome::PreflightAllowed,
                acao_is_wildcard,
                acao_value,
                allow_credentials: self.allow_credentials,
                max_age: self.max_age_secs,
                vary_mask,
                exposed_count: 0,
            };
        }

        // Non-preflight actual request check
        if is_forbidden_method(req.method) {
            return CorsDecision {
                status: 403,
                outcome: CorsOutcome::ForbiddenMethod,
                acao_is_wildcard: false,
                acao_value: String::new(),
                allow_credentials: false,
                max_age: 0,
                vary_mask,
                exposed_count: 0,
            };
        }
        if !self.method_allowed(req.method) && !is_cors_safelisted_method(req.method) {
            return CorsDecision {
                status: 403,
                outcome: CorsOutcome::MethodNotAllowed,
                acao_is_wildcard: false,
                acao_value: String::new(),
                allow_credentials: false,
                max_age: 0,
                vary_mask,
                exposed_count: 0,
            };
        }

        for &(h_name, h_val) in req.actual_headers {
            if !is_cors_safelisted_header(h_name, h_val) && !self.allowed_headers.contains(h_name) {
                return CorsDecision {
                    status: 403,
                    outcome: CorsOutcome::HeaderNotAllowed,
                    acao_is_wildcard: false,
                    acao_value: String::new(),
                    allow_credentials: false,
                    max_age: 0,
                    vary_mask,
                    exposed_count: 0,
                };
            }
        }

        CorsDecision {
            status: 200,
            outcome: CorsOutcome::SimpleAllowed,
            acao_is_wildcard,
            acao_value,
            allow_credentials: self.allow_credentials,
            max_age: 0,
            vary_mask,
            exposed_count: self.exposed_headers.len() as u8,
        }
    }
}
