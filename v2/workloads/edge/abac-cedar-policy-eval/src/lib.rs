#![no_std]
extern crate alloc;

mod arena;
mod corpus;
mod entities;
mod policy;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::arena::reset_arena;
use crate::corpus::{build_bundle_json, generate_requests, make_context, PolicyBundle};
use crate::entities::{EntityStore, EntityUid};
use crate::policy::{authorize, AuthRequest, Decision, Policy};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn verify_kat(policies: &[Policy], store: &EntityStore) -> bool {
    // 1. Alice (Team::edge-core in Dept::eng in Org::acme) deploying her staging worker -> ALLOW
    let req1 = AuthRequest {
        principal: EntityUid::new("User", "alice"),
        action: EntityUid::new("Action", "DeployWorker"),
        resource: EntityUid::new("Worker", "cdn-edge-1"),
        context: make_context(false, "192.168.1.40", 12, None),
    };
    let r1 = authorize(&req1, policies, store);
    if r1.decision != Decision::Allow || r1.determining_permits.len() < 2 {
        return false;
    }

    // 2. Carol rotating jwt-signing-key in prod WITH MFA + 10.x IP -> ALLOW
    let req2 = AuthRequest {
        principal: EntityUid::new("User", "carol"),
        action: EntityUid::new("Action", "RotateSecret"),
        resource: EntityUid::new("Secret", "jwt-signing-key"),
        context: make_context(true, "10.12.34.56", 20, None),
    };
    let r2 = authorize(&req2, policies, store);
    if r2.decision != Decision::Allow {
        return false;
    }

    // 3. Carol rotating jwt-signing-key in prod from untrusted IP -> FORBID overrides PERMIT -> DENY
    let req3 = AuthRequest {
        principal: EntityUid::new("User", "carol"),
        action: EntityUid::new("Action", "RotateSecret"),
        resource: EntityUid::new("Secret", "jwt-signing-key"),
        context: make_context(true, "203.0.113.7", 20, None),
    };
    let r3 = authorize(&req3, policies, store);
    if r3.decision != Decision::Deny || r3.determining_forbids.is_empty() {
        return false;
    }

    // 4. Dave (suspended=true) deploying in prod with break-glass + MFA + 10.x IP -> FORBID -> DENY
    let req4 = AuthRequest {
        principal: EntityUid::new("User", "dave"),
        action: EntityUid::new("Action", "DeployWorker"),
        resource: EntityUid::new("Worker", "auth-gateway"),
        context: make_context(true, "10.1.2.3", 5, Some("INC-999")),
    };
    let r4 = authorize(&req4, policies, store);
    if r4.decision != Decision::Deny || r4.determining_forbids.is_empty() {
        return false;
    }

    // 5. Eve (globex) reading acme resource -> cross-tenant FORBID -> DENY
    let req5 = AuthRequest {
        principal: EntityUid::new("User", "eve"),
        action: EntityUid::new("Action", "GetConfig"),
        resource: EntityUid::new("Worker", "cdn-edge-1"),
        context: make_context(true, "10.1.2.3", 5, None),
    };
    let r5 = authorize(&req5, policies, store);
    if r5.decision != Decision::Deny {
        return false;
    }

    true
}

#[inline]
fn fnv64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    let json = build_bundle_json();
    let bundle: PolicyBundle = match serde_json::from_str(&json) {
        Ok(b) => b,
        Err(_) => return 0xDEAD_0001,
    };

    let store = match EntityStore::build(bundle.entities) {
        Ok(s) => s,
        Err(_) => return 0xDEAD_0002,
    };

    if !verify_kat(&bundle.policies, &store) {
        return 0xDEAD_0003;
    }

    let mut rng = 0x517C_C1B7_2722_0A95u64;
    let requests = generate_requests(&mut rng, 420);

    let mut acc = 14695981039346656037u64;
    let mut allow_cnt = 0u64;
    let mut deny_cnt = 0u64;

    let mut trace_buf = [0u8; 64];
    for req in &requests {
        let resp = authorize(req, &bundle.policies, &store);
        let d_bit = match resp.decision {
            Decision::Allow => {
                allow_cnt += 1;
                1u64
            }
            Decision::Deny => {
                deny_cnt += 1;
                0u64
            }
        };

        let mut p_mask = 0u32;
        for &pi in &resp.determining_permits {
            p_mask |= 1u32 << (pi & 31);
        }
        let mut f_mask = 0u32;
        for &fi in &resp.determining_forbids {
            f_mask |= 1u32 << (fi & 31);
        }

        trace_buf[0..8].copy_from_slice(&d_bit.to_le_bytes());
        trace_buf[8..12].copy_from_slice(&p_mask.to_le_bytes());
        trace_buf[12..16].copy_from_slice(&f_mask.to_le_bytes());
        trace_buf[16..20].copy_from_slice(&resp.eval_errors.to_le_bytes());
        let h_req = xxh3_64(&trace_buf[0..20]);
        acc = fnv64(acc, h_req);
    }

    acc = fnv64(acc, (allow_cnt << 32) | deny_cnt);
    acc = fnv64(acc, xxh3_64(json.as_bytes()));
    acc
}
