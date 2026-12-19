#![no_std]

extern crate alloc;

mod alloc_bump;
mod corpus;
mod policy;
mod trie;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::Xxh3;

use crate::alloc_bump::reset_heap;
use crate::corpus::{build_policies, REQUEST_CORPUS};
use crate::policy::{CorsOutcome, CorsPolicy, VARY_ACRH, VARY_ACRM, VARY_ORIGIN};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn outcome_code(o: CorsOutcome) -> u8 {
    match o {
        CorsOutcome::NotCors => 0,
        CorsOutcome::OriginRejected => 1,
        CorsOutcome::ForbiddenMethod => 2,
        CorsOutcome::MethodNotAllowed => 3,
        CorsOutcome::HeaderNotAllowed => 4,
        CorsOutcome::SimpleAllowed => 5,
        CorsOutcome::PreflightAllowed => 6,
    }
}

fn verify_invariants(policies: &[CorsPolicy]) -> bool {
    // Policy 1: wildcard subdomain matches us-east.app.example.com, rejects app.example.com & evil-app.example.com
    let d1 = policies[1].evaluate(&REQUEST_CORPUS[1]);
    if d1.outcome != CorsOutcome::SimpleAllowed || d1.acao_is_wildcard || (d1.vary_mask & VARY_ORIGIN) == 0 {
        return false;
    }
    let d_spoof = policies[1].evaluate(&REQUEST_CORPUS[4]);
    if d_spoof.outcome != CorsOutcome::OriginRejected {
        return false;
    }
    let d_apex = policies[1].evaluate(&REQUEST_CORPUS[5]);
    if d_apex.outcome != CorsOutcome::OriginRejected {
        return false;
    }
    // Policy 1 preflight: valid PUT + headers
    let d_pre = policies[1].evaluate(&REQUEST_CORPUS[9]);
    if d_pre.outcome != CorsOutcome::PreflightAllowed
        || d_pre.status != 204
        || (d_pre.vary_mask & (VARY_ORIGIN | VARY_ACRM | VARY_ACRH)) != (VARY_ORIGIN | VARY_ACRM | VARY_ACRH)
    {
        return false;
    }
    // Policy 1 preflight: TRACE must be ForbiddenMethod
    let d_trace = policies[1].evaluate(&REQUEST_CORPUS[11]);
    if d_trace.outcome != CorsOutcome::ForbiddenMethod {
        return false;
    }
    // Policy 2: allow_any + allow_credentials must echo exact origin, NEVER '*'
    let d_cred = policies[2].evaluate(&REQUEST_CORPUS[1]);
    if d_cred.outcome != CorsOutcome::SimpleAllowed
        || d_cred.acao_is_wildcard
        || d_cred.acao_value != "https://us-east.app.example.com"
        || !d_cred.allow_credentials
    {
        return false;
    }
    // Policy 0: public CDN without credentials uses '*' and omits Vary: Origin
    let d_pub = policies[0].evaluate(&REQUEST_CORPUS[15]);
    if d_pub.outcome != CorsOutcome::PreflightAllowed || !d_pub.acao_is_wildcard || (d_pub.vary_mask & VARY_ORIGIN) != 0 {
        return false;
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let policies = build_policies();
    if !verify_invariants(&policies) {
        return 0xDEAD_0001;
    }

    let mut hasher = Xxh3::new();
    for round in 0..8u32 {
        hasher.update(&round.to_le_bytes());
        for (p_idx, policy) in policies.iter().enumerate() {
            for (r_idx, req) in REQUEST_CORPUS.iter().enumerate() {
                let d = policy.evaluate(req);
                hasher.update(&[p_idx as u8, r_idx as u8, outcome_code(d.outcome), d.vary_mask]);
                hasher.update(&d.status.to_le_bytes());
                hasher.update(&[
                    d.acao_is_wildcard as u8,
                    d.allow_credentials as u8,
                    d.exposed_count,
                ]);
                hasher.update(&d.max_age.to_le_bytes());
                hasher.update(d.acao_value.as_bytes());
            }
        }
    }

    hasher.digest()
}
