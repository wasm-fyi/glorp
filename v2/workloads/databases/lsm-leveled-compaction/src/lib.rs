mod compaction;
mod manifest;
mod sst;

use crate::compaction::execute_compaction;
use crate::manifest::{VersionSet, NUM_LEVELS};
use crate::sst::{simd_cmp_key16, EntryType, InternalEntry, Key16, SstFile};
use core::cmp::Ordering;
use smallvec::SmallVec;
use std::collections::BTreeMap;
use xxhash_rust::xxh64::xxh64;

fn xorshift64(mut x: u64) -> u64 {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    x
}

fn make_key16(bucket: u16, id: u64) -> Key16 {
    let mut k = [0u8; 16];
    k[0..2].copy_from_slice(&bucket.to_be_bytes());
    k[2..6].copy_from_slice(b"usr:");
    k[6..14].copy_from_slice(&id.to_be_bytes());
    k[14..16].copy_from_slice(&((id as u16).wrapping_mul(37)).to_be_bytes());
    k
}

fn make_val(counter: i64, tag: u64) -> SmallVec<[u8; 24]> {
    let mut v = SmallVec::new();
    v.extend_from_slice(&counter.to_le_bytes());
    v.extend_from_slice(&tag.to_le_bytes());
    v.extend_from_slice(b":payload");
    v
}

fn lsm_point_get(vs: &VersionSet, key: &Key16) -> Option<Vec<u8>> {
    let mut candidates: SmallVec<[InternalEntry; 4]> = SmallVec::new();
    // Search newest-to-oldest in L0, then L1..L4
    for f in vs.levels[0].iter().rev() {
        f.get_versions(key, &mut candidates);
    }
    for lvl in 1..NUM_LEVELS {
        // Disjoint sorted files in L1..L4: binary search
        let idx = vs.levels[lvl]
            .partition_point(|f| simd_cmp_key16(&f.max_key, key) == Ordering::Less);
        if idx < vs.levels[lvl].len() {
            vs.levels[lvl][idx].get_versions(key, &mut candidates);
        }
    }
    if candidates.is_empty() {
        return None;
    }
    candidates.sort_by(|a, b| b.seq.cmp(&a.seq));

    let mut merge_sum: i64 = 0;
    let mut has_merge = false;
    for e in &candidates {
        match e.typ {
            EntryType::Put => {
                if !has_merge {
                    return Some(e.val.to_vec());
                } else {
                    let base = i64::from_le_bytes(e.val[0..8].try_into().unwrap());
                    let mut out = e.val.to_vec();
                    out[0..8].copy_from_slice(&(base.wrapping_add(merge_sum)).to_le_bytes());
                    return Some(out);
                }
            }
            EntryType::Tombstone => {
                if !has_merge {
                    return None;
                } else {
                    let mut out = Vec::with_capacity(8);
                    out.extend_from_slice(&merge_sum.to_le_bytes());
                    return Some(out);
                }
            }
            EntryType::MergeAdd => {
                has_merge = true;
                let d = i64::from_le_bytes(e.val[0..8].try_into().unwrap());
                merge_sum = merge_sum.wrapping_add(d);
            }
        }
    }
    if has_merge {
        let mut out = Vec::with_capacity(8);
        out.extend_from_slice(&merge_sum.to_le_bytes());
        Some(out)
    } else {
        None
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut vs = VersionSet::new();
    let mut oracle: BTreeMap<Key16, Option<Vec<u8>>> = BTreeMap::new();
    let mut rng = 0x9E37_79B9_7F4A_7C15u64;

    // 18 memtable flush epochs across overlapping keyspace + deletes + MergeAdd deltas
    for epoch in 0..18u64 {
        let mut mem: BTreeMap<(Key16, core::cmp::Reverse<u64>), InternalEntry> = BTreeMap::new();
        for op in 0..180u64 {
            rng = xorshift64(rng);
            let bucket = ((rng >> 4) % 8) as u16;
            // Zipf-like skewed hot keys (0..96) + wider cold key range (0..640)
            let raw_id = if (rng & 3) == 0 {
                (rng >> 12) % 96
            } else {
                (rng >> 12) % 640
            };
            let key = make_key16(bucket, raw_id);
            let seq = vs.next_seq;
            vs.next_seq += 1;

            let mode = (rng >> 24) % 10;
            let (typ, val) = if mode < 6 {
                let c = ((epoch * 1000 + op) as i64) * 3 - 500;
                let v = make_val(c, rng ^ seq);
                oracle.insert(key, Some(v.to_vec()));
                (EntryType::Put, v)
            } else if mode < 8 {
                let delta = (((rng >> 32) % 200) as i64) - 50;
                let mut dv = SmallVec::new();
                dv.extend_from_slice(&delta.to_le_bytes());
                let cur = oracle.get(&key).and_then(|o| o.as_ref());
                let new_v = match cur {
                    Some(prev) if prev.len() >= 8 => {
                        let base = i64::from_le_bytes(prev[0..8].try_into().unwrap());
                        let mut nv = prev.clone();
                        nv[0..8].copy_from_slice(&(base.wrapping_add(delta)).to_le_bytes());
                        nv
                    }
                    _ => delta.to_le_bytes().to_vec(),
                };
                oracle.insert(key, Some(new_v));
                (EntryType::MergeAdd, dv)
            } else {
                oracle.insert(key, None);
                (EntryType::Tombstone, SmallVec::new())
            };

            mem.insert(
                (key, core::cmp::Reverse(seq)),
                InternalEntry {
                    key,
                    seq,
                    typ,
                    val,
                },
            );
        }

        let entries: Vec<InternalEntry> = mem.into_values().collect();
        let fid = vs.alloc_file_id();
        let sst = SstFile::build_from_sorted(fid, 0, &entries);
        vs.levels[0].push(sst);

        // Run leveled compaction cycles whenever any level exceeds trigger score
        let mut steps = 0usize;
        while let Some(job) = vs.pick_compaction() {
            execute_compaction(&mut vs, job);
            steps += 1;
            if steps >= 16 {
                break;
            }
        }
    }

    // Drain remaining over-budget compactions
    while let Some(job) = vs.pick_compaction() {
        execute_compaction(&mut vs, job);
    }

    // Verify all L1..L4 SSTables are strictly sorted & non-overlapping
    for lvl in 1..NUM_LEVELS {
        let files = &vs.levels[lvl];
        for i in 1..files.len() {
            if simd_cmp_key16(&files[i - 1].max_key, &files[i].min_key) != Ordering::Less {
                return 0xDEAD_0001 | (lvl as u64);
            }
        }
    }

    // Exhaustive oracle verification across every key touched + 256 absent keys
    let mut hash = 0xCBF2_9CE4_8422_2325u64;
    for (k, expected) in &oracle {
        let actual = lsm_point_get(&vs, k);
        if &actual != expected {
            return 0xDEAD_1000;
        }
        let h_entry = match actual {
            Some(ref bytes) => xxh64(bytes, 0x12345678),
            None => 0xDEAD_BEEF,
        };
        hash ^= h_entry;
        hash = hash.wrapping_mul(0x100_0000_01B3);
    }

    for miss in 0..256u64 {
        let k = make_key16(99, miss + 10000);
        if lsm_point_get(&vs, &k).is_some() {
            return 0xDEAD_2000 | miss;
        }
    }

    for lvl in 0..NUM_LEVELS {
        hash ^= (vs.levels[lvl].len() as u64) << (lvl * 8);
        hash ^= (vs.level_bytes(lvl) as u64).wrapping_mul(31);
        for f in &vs.levels[lvl] {
            hash ^= f.file_id.wrapping_mul(0x9E37_79B9_7F4A_7C15)
                ^ (f.comp_bytes as u64)
                ^ f.smallest_seq.rotate_left(11)
                ^ f.largest_seq.rotate_left(29);
        }
        hash = hash.wrapping_mul(0x100_0000_01B3);
    }
    hash ^= vs.compactions_run.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    hash ^= vs.trivial_moves.wrapping_mul(0xBF58_476D_1CE4_E5B9);
    hash ^= vs.bytes_read ^ vs.bytes_written.rotate_left(17) ^ vs.tombstones_dropped.rotate_left(33);
    hash
}
