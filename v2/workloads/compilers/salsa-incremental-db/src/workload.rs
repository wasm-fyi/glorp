use alloc::format;
use alloc::vec::Vec;
use crate::db::{Durability, QueryKey, SalsaDb};

const NUM_MODULES: u16 = 10;

fn generate_module_source(mid: u16, body_bias: i32, extra_param: bool, comment_tag: u32) -> Vec<u8> {
    let mut s = alloc::string::String::new();
    // Comments test SIMD128 comment skipping + LexTokens early cutoff
    s.push_str(&format!("# module {} rev-comment {}\n", mid, comment_tag));
    if mid > 0 {
        s.push_str(&format!("import {};\n", mid - 1));
    }
    if mid >= 3 {
        s.push_str(&format!("import {};\n", mid / 2));
    }

    let c1 = 7 + body_bias;
    let c2 = 13 + (mid as i32) * 3;
    if extra_param {
        s.push_str(&format!(
            "fn f_{}(a, b, c) -> i32 {{\n  let t0 = a * {} + b;\n  let t1 = t0 - c * {};\n  return t1 + {};\n}}\n",
            mid, c1, c2, body_bias + 5
        ));
    } else {
        s.push_str(&format!(
            "fn f_{}(a, b) -> i32 {{\n  let t0 = a * {} + b;\n  let t1 = t0 + {} * 2;\n  return t1 - {};\n}}\n",
            mid, c1, c2, body_bias
        ));
    }

    // Add a helper function calling the previous module's function
    if mid > 0 {
        s.push_str(&format!(
            "fn g_{}(x) -> i32 {{\n  let r = f_{}(x, {});\n  return r * 3 + x;\n}}\n",
            mid, mid - 1, c1
        ));
    } else {
        s.push_str(&format!(
            "fn g_0(x) -> i32 {{\n  let r = f_0(x, {});\n  return r + 11;\n}}\n",
            c2
        ));
    }

    // Bulk-memory copy into Vec<u8>
    let mut out = Vec::new();
    out.extend_from_slice(s.as_bytes());
    out
}

fn clean_rebuild_hash(sources: &[Vec<u8>], flags: u8) -> u64 {
    let mut clean = SalsaDb::new(NUM_MODULES);
    clean.set_flags(flags);
    for (idx, src) in sources.iter().enumerate() {
        clean.set_source(idx as u16, src.clone(), Durability::Low);
    }
    clean.link_program()
}

pub fn run_salsa_workload() -> u64 {
    let mut db = SalsaDb::new(NUM_MODULES);
    let mut sources: Vec<Vec<u8>> = Vec::with_capacity(NUM_MODULES as usize);
    let mut cur_flags: u8 = 1;

    db.set_flags(cur_flags);
    for m in 0..NUM_MODULES {
        let dur = if m < 3 { Durability::Medium } else { Durability::Low };
        let src = generate_module_source(m, m as i32, false, 0);
        sources.push(src.clone());
        db.set_source(m, src, dur);
    }

    let mut digest = db.link_program();
    if digest != clean_rebuild_hash(&sources, cur_flags) {
        return 0xDEAD0001;
    }

    // Sequence of 32 incremental IDE edits:
    for step in 0u32..32 {
        let target = (step as u16 * 3 + 1) % NUM_MODULES;
        match step % 4 {
            0 => {
                // Whitespace/comment-only edit: LexTokens must early-cutoff!
                let cut_before = db.stats.early_cutoffs;
                let recomp_before = db.stats.recomputes;
                let src = generate_module_source(target, target as i32, false, step + 100);
                sources[target as usize] = src.clone();
                let dur = if target < 3 { Durability::Medium } else { Durability::Low };
                db.set_source(target, src, dur);
                let h = db.link_program();
                digest ^= h.rotate_left((step & 31) as u32);
                if db.stats.early_cutoffs <= cut_before {
                    return 0xDEAD0002;
                }
                // Only LexTokens should have recomputed for that module!
                if db.stats.recomputes - recomp_before > 1 {
                    return 0xDEAD0003;
                }
            }
            1 => {
                // Body-only edit (same signature): ItemSignatures must early-cutoff!
                let cut_before = db.stats.early_cutoffs;
                let src = generate_module_source(target, (step as i32) * 5 + 3, false, step + 200);
                sources[target as usize] = src.clone();
                let dur = if target < 3 { Durability::Medium } else { Durability::Low };
                db.set_source(target, src, dur);
                let h = db.link_program();
                digest ^= h.rotate_left((step & 31) as u32);
                if db.stats.early_cutoffs <= cut_before {
                    return 0xDEAD0004;
                }
            }
            2 => {
                // Signature edit (changes arity of f_target -> propagates to downstream importing modules!)
                let src = generate_module_source(target, (step as i32) + 11, true, step + 300);
                sources[target as usize] = src.clone();
                let dur = if target < 3 { Durability::Medium } else { Durability::Low };
                db.set_source(target, src, dur);
                let h = db.link_program();
                digest ^= h.rotate_left((step & 31) as u32);
                // Revert signature back on next cycle? Keep as-is and test clean rebuild parity!
                let src_revert = generate_module_source(target, target as i32, false, step + 301);
                sources[target as usize] = src_revert.clone();
                db.set_source(target, src_revert, dur);
                let h2 = db.link_program();
                digest ^= h2;
            }
            _ => {
                // High-durability compiler flag flip (0 <-> 1)
                cur_flags ^= 1;
                db.set_flags(cur_flags);
                let h = db.link_program();
                digest ^= h.rotate_left(7);
            }
        }

        // Verify incremental result matches clean from-scratch build every 4 steps
        if (step & 3) == 3 {
            if db.link_program() != clean_rebuild_hash(&sources, cur_flags) {
                return 0xDEAD0005 | (step as u64);
            }
        }
    }

    // Also query durability skip explicitly by querying a Medium-durability module after Low-only edit
    let skips_before = db.stats.durability_skips;
    let low_src = generate_module_source(9, 99, false, 999);
    sources[9] = low_src.clone();
    db.set_source(9, low_src, Durability::Low);
    let _ = db.fetch(QueryKey::ItemSignatures(0));
    if db.stats.durability_skips <= skips_before {
        return 0xDEAD0006;
    }

    // Mix Salsa verification counters into final checksum
    digest = digest.wrapping_mul(0x9E3779B97F4A7C15) ^ (db.stats.cache_hits as u64);
    digest = digest.wrapping_mul(0xBF58476D1CE4E5B9) ^ ((db.stats.early_cutoffs as u64) << 16);
    digest = digest.wrapping_mul(0x94D049BB133111EB) ^ ((db.stats.durability_skips as u64) << 32);
    digest
}
