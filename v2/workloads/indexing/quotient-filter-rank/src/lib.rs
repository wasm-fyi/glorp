mod qf;

use qf::QuotientFilter;
use rustc_hash::FxHashSet;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = 0x9e3779b97f4a7c15u64;
    let mut digest = 14695981039346656037u64;

    // 1. Build two Bender Quotient Filters (q=12 => 4096 slots, r=29 => packed 32-bit slots)
    let q_bits = 12u32;
    let r_bits = 29u32;
    let seed = 0x517cc1b727220a95u64;

    let mut qf_a = QuotientFilter::new(q_bits, r_bits, seed);
    let mut qf_b = QuotientFilter::new(q_bits, r_bits, seed);
    let mut ref_a = FxHashSet::default();
    let mut ref_b = FxHashSet::default();

    // Populate filter A to ~60% load factor (2450 keys) with overlapping clusters
    let mut keys_a = Vec::with_capacity(2450);
    for _ in 0..2450 {
        let k = splitmix64(&mut rng);
        if ref_a.insert(k) {
            if !qf_a.insert(k) {
                return 0xDEAD0001;
            }
            keys_a.push(k);
        }
    }

    // Audit A with SIMD128 + run invariant checker
    let (hash_a, cnt_a) = match qf_a.simd_audit_and_verify() {
        Ok(v) => v,
        Err(e) => return 0xDEAD0100 | (e as u64),
    };
    digest = fnv1a64(digest, hash_a);
    digest = fnv1a64(digest, cnt_a as u64);

    // Zero false negatives check on A
    for &k in &keys_a {
        if !qf_a.may_contain(k) {
            return 0xDEAD0002;
        }
    }

    // Delete 350 keys from A using Bender shift-back deletion
    for i in (0..keys_a.len()).step_by(7) {
        let k = keys_a[i];
        if !qf_a.remove(k) {
            return 0xDEAD0003;
        }
        ref_a.remove(&k);
    }

    let (hash_a2, cnt_a2) = match qf_a.simd_audit_and_verify() {
        Ok(v) => v,
        Err(e) => return 0xDEAD0200 | (e as u64),
    };
    digest = fnv1a64(digest, hash_a2);
    digest = fnv1a64(digest, cnt_a2 as u64);

    for &k in &ref_a {
        if !qf_a.may_contain(k) {
            return 0xDEAD0004;
        }
    }

    // Populate filter B (~1100 keys, partial overlap with A)
    for (idx, &k) in keys_a.iter().enumerate() {
        if idx % 11 == 0 && ref_a.contains(&k) {
            qf_b.insert(k);
            ref_b.insert(k);
        }
    }
    for _ in 0..950 {
        let k = splitmix64(&mut rng);
        if ref_b.insert(k) {
            if !qf_b.insert(k) {
                return 0xDEAD0005;
            }
        }
    }

    // 2. Cache-local linear merge of A and B without re-hashing
    let merged = QuotientFilter::merge(&qf_a, &qf_b);
    let (hash_m, cnt_m) = match merged.simd_audit_and_verify() {
        Ok(v) => v,
        Err(e) => return 0xDEAD0300 | (e as u64),
    };
    digest = fnv1a64(digest, hash_m);
    digest = fnv1a64(digest, cnt_m as u64);

    // Every member of A union B must be present in merged
    for &k in ref_a.iter().chain(ref_b.iter()) {
        if !merged.may_contain(k) {
            return 0xDEAD0006;
        }
    }

    // Probe 4096 unseen keys to measure negative query behavior & false-positive count
    let mut fp = 0u64;
    for _ in 0..4096 {
        let probe = splitmix64(&mut rng);
        if !ref_a.contains(&probe) && !ref_b.contains(&probe) && merged.may_contain(probe) {
            fp += 1;
        }
    }
    digest = fnv1a64(digest, fp);

    digest
}
