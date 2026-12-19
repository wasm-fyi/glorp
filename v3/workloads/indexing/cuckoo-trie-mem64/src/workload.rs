use crate::cuckoo_trie::CuckooTrie64;
use crate::simd_ops::{simd_lcp, simd_relaxed_digest};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

fn format_url_key(rng: &mut ChaCha8Rng, idx: usize, out: &mut Vec<u8>) {
    const TLDS: [&[u8]; 4] = [b"org.wasmfyi", b"com.cloudidx", b"io.glorp", b"net.storage"];
    const SERVICES: [&[u8]; 6] = [b"shard", b"ingest", b"query", b"compact", b"catalog", b"router"];
    out.clear();
    out.extend_from_slice(TLDS[idx % TLDS.len()]);
    out.push(b'.');
    out.extend_from_slice(SERVICES[(idx / 4) % SERVICES.len()]);
    out.push(b'.');
    let region = (rng.next_u32() % 12) as u8;
    out.push(b'r');
    out.push(b'0' + (region / 10));
    out.push(b'0' + (region % 10));
    out.push(b'/');
    let mut n = (idx as u64).wrapping_mul(2654435761) ^ (rng.next_u64() & 0xFFFF);
    for _ in 0..8 {
        let nibble = (n & 0xF) as u8;
        out.push(if nibble < 10 { b'0' + nibble } else { b'a' + (nibble - 10) });
        n >>= 4;
    }
}

fn format_composite_key(rng: &mut ChaCha8Rng, idx: usize, out: &mut Vec<u8>) {
    out.clear();
    let tenant = ((idx % 24) as u32).to_be_bytes();
    let ts = (1_700_000_000u32 + (idx as u32) * 17 + (rng.next_u32() & 31)).to_be_bytes();
    let entity = ((rng.next_u32() & 0x00FF_FFFF) | 0x0100_0000).to_be_bytes();
    out.extend_from_slice(b"db:");
    out.extend_from_slice(&tenant);
    out.extend_from_slice(&ts);
    out.extend_from_slice(&entity);
}

pub fn run_cuckoo_trie_workload() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0xC00C_0071_E640_2026);
    let mut trie = CuckooTrie64::new(1024);
    let mut ref_map: FxHashMap<Vec<u8>, u64> = FxHashMap::default();
    let mut key_corpus: Vec<(Vec<u8>, u64)> = Vec::with_capacity(2400);

    let mut buf = Vec::with_capacity(48);
    for i in 0..2400usize {
        if (i & 1) == 0 {
            format_url_key(&mut rng, i, &mut buf);
        } else {
            format_composite_key(&mut rng, i, &mut buf);
        }
        let val = ((i as u64 + 1) << 32) ^ xxh64(&buf, 0x1234_5678);
        trie.insert(&buf, val);
        ref_map.insert(buf.clone(), val);
        key_corpus.push((buf.clone(), val));
    }

    // Overwrite 250 existing keys with updated values
    for i in (0..2400).step_by(10) {
        let k = &key_corpus[i].0;
        let new_val = key_corpus[i].1 ^ 0xDEAD_BEEF_CAFE_0001;
        trie.insert(k, new_val);
        ref_map.insert(k.clone(), new_val);
    }

    // Delete 150 keys and verify removal
    let mut deleted_ok = 0u64;
    for i in (5..2400).step_by(16) {
        let k = &key_corpus[i].0;
        if ref_map.remove(k).is_some() && trie.delete(k) {
            deleted_ok += 1;
        }
    }

    // Point lookups + SIMD LCP checks
    let mut hit_count = 0u64;
    let mut miss_count = 0u64;
    let mut lcp_acc = 0u64;
    let mut value_words: SmallVec<[u64; 64]> = SmallVec::new();

    for (idx, (k, _)) in key_corpus.iter().enumerate() {
        let expected = ref_map.get(k).copied();
        let got = trie.get(k);
        if got == expected {
            if let Some(v) = got {
                hit_count += 1;
                if value_words.len() < 64 {
                    value_words.push(v);
                }
            } else {
                miss_count += 1;
            }
        }
        if idx > 0 {
            lcp_acc = lcp_acc.wrapping_add(simd_lcp(k, &key_corpus[idx - 1].0) as u64);
        }
    }

    // Negative lookups for synthesized non-existent keys
    let mut neg_misses = 0u64;
    for i in 0..200usize {
        buf.clear();
        buf.extend_from_slice(b"zzz.missing.prefix.");
        buf.extend_from_slice(&(i as u32).to_be_bytes());
        if trie.get(&buf).is_none() {
            neg_misses += 1;
        }
    }

    // Build sorted reference keys for ordered lower_bound & range_scan checks
    let mut sorted_ref: Vec<(Vec<u8>, u64)> = ref_map.into_iter().collect();
    sorted_ref.sort_by(|a, b| a.0.cmp(&b.0));

    let mut lb_matches = 0u64;
    let mut lb_key = Vec::with_capacity(48);
    for i in (0..sorted_ref.len()).step_by(9) {
        let mut probe = sorted_ref[i].0.clone();
        if !probe.is_empty() && (i & 1) == 1 {
            // Mutate last byte slightly downward to probe between keys
            let last = probe.last_mut().unwrap();
            *last = last.saturating_sub(1);
        }
        let ref_pos = sorted_ref.partition_point(|(k, _)| k.as_slice() < probe.as_slice());
        let expected = sorted_ref.get(ref_pos).map(|(k, v)| (k.as_slice(), *v));
        let got_val = trie.lower_bound(&probe, &mut lb_key);
        if let (Some((ek, ev)), Some(gv)) = (expected, got_val) {
            if lb_key.as_slice() == ek && gv == ev {
                lb_matches += 1;
            }
        } else if expected.is_none() && got_val.is_none() {
            lb_matches += 1;
        }
    }

    // Ordered range scans
    let mut range_digest = 0u64;
    for w in (0..sorted_ref.len().saturating_sub(40)).step_by(120) {
        let lo = &sorted_ref[w].0;
        let hi = &sorted_ref[w + 35].0;
        let (cnt, h) = trie.range_scan(lo, hi, 64);
        range_digest = range_digest.wrapping_mul(1099511628211) ^ ((cnt as u64) << 40) ^ h;
    }

    let stats = trie.stats();
    let simd_mix = simd_relaxed_digest(&value_words);

    let mut summary = [0u64; 16];
    summary[0] = hit_count;
    summary[1] = miss_count;
    summary[2] = deleted_ok;
    summary[3] = neg_misses;
    summary[4] = lb_matches;
    summary[5] = lcp_acc;
    summary[6] = range_digest;
    summary[7] = simd_mix;
    summary[8] = stats.num_keys as u64;
    summary[9] = stats.num_internal as u64;
    summary[10] = stats.num_buckets;
    summary[11] = stats.evictions;
    summary[12] = stats.cycle_catches;
    summary[13] = stats.rehashes as u64;
    summary[14] = stats.arena_used;
    summary[15] = stats.leaf_chain_digest;

    let mut bytes = [0u8; 16 * 8];
    for (i, w) in summary.iter().enumerate() {
        bytes[i * 8..(i + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    xxh64(&bytes, 0x71E6_40C0_0C00_1234)
}
