//! DNSSEC DNSKEY/DS/RRSIG/NSEC3 validation pipeline workload.

mod corpus;
mod dnssec;
mod wire;

use xxhash_rust::xxh64::xxh64;

use corpus::{
    build_compressed_rrset_packet, build_nsec3_chain, encode_wire_name, make_dnskey_rdata,
    make_ds_rdata, sample_ns_apex_payloads, sample_rr_payloads,
};
use dnssec::{
    dnssec_throw_fault, parse_nsec3, verify_ds_to_dnskey, verify_nsec3_closest_encloser_nxdomain,
    verify_rrsig_over_rrset, Nsec3Record,
};
use wire::{parse_rr, CanonicalRr, TYPE_RRSIG};

#[link(wasm_import_module = "env")]
extern "C" {
    fn dnssec_run_guarded(ctx: i32, step_idx: i32, out_status_ptr: i32) -> u64;
}

struct ChainContext {
    now_epoch: u32,
}

#[no_mangle]
pub extern "C" fn dnssec_exec_step(ctx_ptr: i32, step_idx: i32) -> u64 {
    let ctx = unsafe { &*(ctx_ptr as *const ChainContext) };
    let now = ctx.now_epoch;
    let round = (step_idx as usize) & 0xFFFF;

    // 4-step pipeline per round:
    //   0: valid DS -> DNSKEY chain + RRSIG over out-of-order mixed-case compressed RRset
    //   1: valid NSEC3 closest-encloser non-existence proof (iterated SHA-1 + Base32hex)
    //   2: negative test - tampered RRSIG signature (throws Wasm exception -103)
    //   3: negative test - broken DS digest or missing NSEC3 coverage (throws -102 / -104)
    let zone_apex = encode_wire_name("example.org.");
    let ksk = make_dnskey_rdata(257, 13, 0x1111_2222_3333_4444 ^ (round as u64));
    let zsk = make_dnskey_rdata(256, 13, 0x5555_6666_7777_8888 ^ (round as u64));
    let ds = make_ds_rdata(&zone_apex, &ksk, 2);

    match round % 4 {
        0 => {
            let key_tag = verify_ds_to_dnskey(&ds, &zone_apex, &ksk);

            let owner = if (round & 4) == 0 {
                "WWW.Example.ORG."
            } else {
                "Mail.EXAMPLE.Org."
            };
            let payloads = if (round & 8) == 0 {
                sample_rr_payloads(round)
            } else {
                sample_ns_apex_payloads()
            };

            let (pkt, ans_off, signer_canon) = build_compressed_rrset_packet(
                owner,
                "ExAmPlE.OrG.",
                &payloads,
                &zsk,
                3600,
                now - 3600,
                now + 86400,
                false,
            );

            let total_ans = payloads.len() + 1;
            let mut pos = ans_off;
            let mut rrset: Vec<CanonicalRr> = Vec::with_capacity(payloads.len());
            let mut rrsig: Option<CanonicalRr> = None;

            for _ in 0..total_ans {
                let (rr, next_pos) = match parse_rr(&pkt, pos) {
                    Ok(v) => v,
                    Err(e) => unsafe { dnssec_throw_fault(e) },
                };
                if rr.rtype == TYPE_RRSIG {
                    rrsig = Some(rr);
                } else {
                    rrset.push(rr);
                }
                pos = next_pos;
            }

            let sig = match rrsig {
                Some(s) => s,
                None => unsafe { dnssec_throw_fault(-103) },
            };
            let tbs_hash = verify_rrsig_over_rrset(&sig, &mut rrset, &signer_canon, &zsk, now);
            let h1 = xxh64(&tbs_hash, key_tag as u64);
            let mut acc = h1;
            for rr in &rrset {
                acc ^= xxh64(&rr.rdata, acc);
            }
            acc
        }
        1 => {
            // Build NSEC3 chain for example.org with salt + 12 iterations
            let salt = [0xABu8, 0xCD, (round & 0xFF) as u8, 0xEF];
            let iters = 12 + ((round as u16) & 7);
            let zone_names: [(&str, &[u16], u8); 5] = [
                ("example.org.", &[1, 2, 6, 46, 48, 51], 0),
                ("api.example.org.", &[1, 28, 46], 0),
                ("cdn.example.org.", &[5, 46], 0),
                ("sub.example.org.", &[2], 1),
                ("www.example.org.", &[1, 28, 46], 0),
            ];
            let nsec3_rrs = build_nsec3_chain(&zone_apex, &zone_names, &salt, iters);
            let parsed: Vec<Nsec3Record> = nsec3_rrs
                .iter()
                .map(|r| match parse_nsec3(r) {
                    Ok(v) => v,
                    Err(e) => unsafe { dnssec_throw_fault(e) },
                })
                .collect();

            let qname = if (round & 4) == 0 {
                encode_wire_name("nonexistent.api.example.org.")
            } else {
                encode_wire_name("deep.missing.sub.example.org.")
            };
            let (flags, nc_hash) =
                verify_nsec3_closest_encloser_nxdomain(&qname, &zone_apex, &parsed);
            xxh64(&nc_hash, flags as u64)
        }
        2 => {
            // Intentional tampered signature -> caught by Wasm 3.0 try_table
            let payloads = sample_rr_payloads(round);
            let (pkt, ans_off, signer_canon) = build_compressed_rrset_packet(
                "BadSig.Example.ORG.",
                "example.org.",
                &payloads,
                &zsk,
                300,
                now - 100,
                now + 1000,
                true,
            );
            let mut pos = ans_off;
            let mut rrset = Vec::new();
            let mut rrsig = None;
            for _ in 0..=payloads.len() {
                let (rr, next_pos) = match parse_rr(&pkt, pos) {
                    Ok(v) => v,
                    Err(e) => unsafe { dnssec_throw_fault(e) },
                };
                if rr.rtype == TYPE_RRSIG {
                    rrsig = Some(rr);
                } else {
                    rrset.push(rr);
                }
                pos = next_pos;
            }
            let sig = rrsig.unwrap();
            let h = verify_rrsig_over_rrset(&sig, &mut rrset, &signer_canon, &zsk, now);
            xxh64(&h, 0)
        }
        _ => {
            // Intentional DS digest tampering or malformed compression loop
            if (round & 4) == 0 {
                let mut bad_ds = ds.clone();
                bad_ds[6] ^= 0xFF;
                let tag = verify_ds_to_dnskey(&bad_ds, &zone_apex, &ksk);
                tag as u64
            } else {
                // Self-referential DNS pointer loop -> throws -101
                let loop_pkt = [0xC0u8, 0x00, 0x00, 0x01, 0x00, 0x01];
                match wire::parse_canonical_name(&loop_pkt, 0) {
                    Ok((n, _)) => xxh64(&n, 1),
                    Err(e) => unsafe { dnssec_throw_fault(e) },
                }
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ctx = ChainContext {
        now_epoch: 1_766_100_000,
    };
    let mut acc: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut status: i32 = 0;

    for step in 0..64i32 {
        let dig = unsafe {
            dnssec_run_guarded(
                (&ctx as *const ChainContext) as i32,
                step,
                (&mut status as *mut i32) as i32,
            )
        };
        acc = acc
            .wrapping_mul(0xBF58_476D_1CE4_E5B9)
            ^ dig
            ^ ((status as i64 as u64).wrapping_mul(0x94D0_49BB_1331_11EB));
        acc = acc.rotate_left(17);
    }
    acc
}
