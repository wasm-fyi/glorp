#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;
use xxhash_rust::xxh3::xxh3_64_with_seed;

const BIT_OCCUPIED: u32 = 1 << 0;
const BIT_CONTINUATION: u32 = 1 << 1;
const BIT_SHIFTED: u32 = 1 << 2;
const META_MASK: u32 = 0x7;

/// Packed 32-bit slot: low 3 bits = (is_shifted, is_continuation, is_occupied), high 29 bits = remainder.
#[derive(Clone)]
pub struct QuotientFilter {
    pub q_bits: u32,
    pub r_bits: u32,
    pub capacity: usize,
    pub slots: Vec<u32>,
    pub count: usize,
    pub seed: u64,
}

#[inline]
fn is_occupied(s: u32) -> bool {
    (s & BIT_OCCUPIED) != 0
}

#[inline]
fn is_continuation(s: u32) -> bool {
    (s & BIT_CONTINUATION) != 0
}

#[inline]
fn is_shifted(s: u32) -> bool {
    (s & BIT_SHIFTED) != 0
}

#[inline]
fn is_empty_slot(s: u32) -> bool {
    (s & META_MASK) == 0
}

#[inline]
fn is_cluster_start(s: u32) -> bool {
    !is_empty_slot(s) && !is_shifted(s) && !is_continuation(s)
}

#[inline]
fn is_run_start(s: u32) -> bool {
    !is_empty_slot(s) && !is_continuation(s)
}

#[inline]
fn slot_rem(s: u32) -> u32 {
    s >> 3
}

#[inline]
fn make_slot(meta: u32, rem: u32) -> u32 {
    (rem << 3) | (meta & META_MASK)
}

impl QuotientFilter {
    pub fn new(q_bits: u32, r_bits: u32, seed: u64) -> Self {
        assert!(q_bits >= 4 && q_bits <= 16);
        assert!(r_bits >= 4 && r_bits <= 29);
        let capacity = 1usize << q_bits;
        Self {
            q_bits,
            r_bits,
            capacity,
            slots: vec![0u32; capacity],
            count: 0,
            seed,
        }
    }

    #[inline]
    fn mask(&self) -> usize {
        self.capacity - 1
    }

    #[inline]
    fn incr(&self, idx: usize) -> usize {
        (idx + 1) & self.mask()
    }

    #[inline]
    fn decr(&self, idx: usize) -> usize {
        (idx + self.capacity - 1) & self.mask()
    }

    #[inline]
    pub fn fingerprint(&self, key: u64) -> (usize, u32) {
        let h = xxh3_64_with_seed(&key.to_le_bytes(), self.seed);
        let q = ((h >> self.r_bits) as usize) & self.mask();
        let r_mask = if self.r_bits == 32 {
            u32::MAX
        } else {
            (1u32 << self.r_bits) - 1
        };
        let r = (h as u32) & r_mask;
        (q, r)
    }

    /// Locate the start index of the run corresponding to canonical quotient `fq`.
    /// Assumes `is_occupied(slots[fq])` is true.
    fn find_run_index(&self, fq: usize) -> usize {
        // Walk backwards to the start of the cluster containing fq.
        let mut b = fq;
        while is_shifted(self.slots[b]) {
            b = self.decr(b);
        }
        // Count how many occupied canonical slots exist in [b, fq).
        let mut s = b;
        while b != fq {
            // Advance s past the current run.
            loop {
                s = self.incr(s);
                if !is_continuation(self.slots[s]) {
                    break;
                }
            }
            // Advance b to next occupied canonical slot.
            loop {
                b = self.incr(b);
                if is_occupied(self.slots[b]) || b == fq {
                    break;
                }
            }
        }
        s
    }

    pub fn may_contain(&self, key: u64) -> bool {
        let (fq, fr) = self.fingerprint(key);
        if !is_occupied(self.slots[fq]) {
            return false;
        }
        let mut s = self.find_run_index(fq);
        loop {
            let r = slot_rem(self.slots[s]);
            if r == fr {
                return true;
            }
            if r > fr {
                return false;
            }
            s = self.incr(s);
            if !is_continuation(self.slots[s]) {
                return false;
            }
        }
    }

    /// Shift slots [pos .. empty) right by 1, preserving each slot's own `is_occupied` bit in place.
    fn insert_into(&mut self, pos: usize, mut val_slot: u32) {
        let mut cur = pos;
        let mut prev_occupied = is_occupied(self.slots[cur]);
        loop {
            let existing = self.slots[cur];
            let was_empty = is_empty_slot(existing);
            // Put val_slot into cur, keeping cur's original is_occupied bit.
            let mut placed = (val_slot & !BIT_OCCUPIED) | (if prev_occupied { BIT_OCCUPIED } else { 0 });
            if cur != pos || is_shifted(val_slot) {
                // Everything shifted right becomes shifted unless it wasn't.
                // Note: caller sets BIT_SHIFTED appropriately on val_slot for initial position.
                if cur != pos {
                    placed |= BIT_SHIFTED;
                }
            }
            self.slots[cur] = placed;
            if was_empty {
                break;
            }
            // Prepare existing element to move to cur + 1: strip its old is_occupied bit and mark shifted.
            val_slot = (existing & !BIT_OCCUPIED) | BIT_SHIFTED;
            cur = self.incr(cur);
            prev_occupied = is_occupied(self.slots[cur]);
        }
    }

    pub fn insert(&mut self, key: u64) -> bool {
        let (fq, fr) = self.fingerprint(key);
        self.insert_fp(fq, fr)
    }

    pub fn insert_fp(&mut self, fq: usize, fr: u32) -> bool {
        if self.count + 1 >= self.capacity {
            return false;
        }
        let s_fq = self.slots[fq];
        if is_empty_slot(s_fq) {
            self.slots[fq] = make_slot(BIT_OCCUPIED, fr);
            self.count += 1;
            return true;
        }

        let was_occ = is_occupied(s_fq);
        if !was_occ {
            self.slots[fq] |= BIT_OCCUPIED;
        }

        let start = self.find_run_index(fq);
        let mut s = start;

        if was_occ {
            // Scan existing run for sorted insertion point (or duplicate).
            loop {
                let r = slot_rem(self.slots[s]);
                if r == fr {
                    return true;
                }
                if r > fr {
                    break;
                }
                s = self.incr(s);
                if !is_continuation(self.slots[s]) {
                    break;
                }
            }

            if s == start {
                // New minimum of existing run: old start becomes continuation & shifted.
                let old_start = self.slots[start];
                let old_occ = old_start & BIT_OCCUPIED;
                let moved = (old_start & !BIT_OCCUPIED) | BIT_CONTINUATION | BIT_SHIFTED;
                let new_head = make_slot(old_occ | (if start != fq { BIT_SHIFTED } else { 0 }), fr);
                self.slots[start] = new_head;
                let next = self.incr(start);
                self.insert_into(next, moved);
            } else {
                // Inserted inside/at end of existing run as a continuation & shifted.
                let new_elem = make_slot(BIT_CONTINUATION | BIT_SHIFTED, fr);
                self.insert_into(s, new_elem);
            }
        } else {
            // New run starting at `start` (which might be == fq or > fq if displaced by prior cluster).
            let shifted = if start != fq { BIT_SHIFTED } else { 0 };
            let new_elem = make_slot(shifted, fr);
            self.insert_into(start, new_elem);
        }

        self.count += 1;
        true
    }

    pub fn remove(&mut self, key: u64) -> bool {
        let (fq, fr) = self.fingerprint(key);
        if !is_occupied(self.slots[fq]) {
            return false;
        }
        let run_start = self.find_run_index(fq);
        let mut s = run_start;
        loop {
            let r = slot_rem(self.slots[s]);
            if r == fr {
                break;
            }
            if r > fr {
                return false;
            }
            s = self.incr(s);
            if !is_continuation(self.slots[s]) {
                return false;
            }
        }

        // Removing element at `s`.
        let next_after_s = self.incr(s);
        let run_had_more = is_continuation(self.slots[next_after_s]);
        if s == run_start && !run_had_more {
            // Only element in this run -> clear fq's occupied bit.
            self.slots[fq] &= !BIT_OCCUPIED;
        }

        // Shift elements left until we hit an empty slot or a cluster start.
        let mut sp = s;
        let mut curr_is_run_start = s == run_start;
        loop {
            let np = self.incr(sp);
            let next_slot = self.slots[np];
            let next_empty = is_empty_slot(next_slot);
            let next_cluster_start = is_cluster_start(next_slot);

            if next_empty || next_cluster_start {
                // Clear element at sp (keeping sp's is_occupied bit).
                self.slots[sp] &= BIT_OCCUPIED;
                break;
            }

            let mut moved = next_slot & !BIT_OCCUPIED;
            if curr_is_run_start && is_continuation(moved) {
                // Next element in the same run becomes the new run start.
                moved &= !BIT_CONTINUATION;
            }
            // If the run we were deleting from vanished (`curr_is_run_start` and next was NOT continuation),
            // wait: if `next` is a run start, check whether its canonical slot is `sp`.
            if !is_continuation(moved) {
                // Find canonical slot for this run start to see if it is now at its home slot `sp`.
                // A run start at `np` had canonical slot <= `np`; if we pull it to `sp`,
                // it becomes unshifted iff `sp` is its canonical slot.
                if self.canonical_of_run_start(sp, np) == sp {
                    moved &= !BIT_SHIFTED;
                }
            }
            let keep_occ = self.slots[sp] & BIT_OCCUPIED;
            self.slots[sp] = moved | keep_occ;
            sp = np;
            curr_is_run_start = false;
        }

        self.count -= 1;
        true
    }

    /// Determine canonical quotient for a run start currently sitting at `np` (moving to `sp = np - 1`).
    fn canonical_of_run_start(&self, sp: usize, np: usize) -> usize {
        // Walk backwards to cluster start.
        let mut b = sp;
        while is_shifted(self.slots[b]) {
            b = self.decr(b);
        }
        // Count how many run starts exist strictly before `np` in this cluster;
        // the k-th occupied canonical slot from `b` is the canonical slot for `np`.
        let mut runs_before = 0usize;
        let mut scan = b;
        while scan != np {
            if is_run_start(self.slots[scan]) && scan != sp {
                runs_before += 1;
            } else if scan == sp && runs_before > 0 {
                // `sp` is being overwritten, don't double count it unless it wasn't the deleted run start
            }
            scan = self.incr(scan);
        }
        // Actually simpler: count occupied bits from cluster start `b` up to `np`:
        // Wait: when `sp` is overwritten, the remaining runs starting before `np` match the remaining occupied bits!
        // Re-count runs in [b .. np) excluding `sp`:
        let mut k = 0usize;
        let mut p = b;
        while p != np {
            if p != sp && is_run_start(self.slots[p]) {
                k += 1;
            }
            p = self.incr(p);
        }
        // Find k-th occupied slot starting from b (0-indexed).
        let mut q = b;
        loop {
            if is_occupied(self.slots[q]) {
                if k == 0 {
                    return q;
                }
                k -= 1;
            }
            q = self.incr(q);
        }
    }

    /// Cache-local linear-time merge of two Quotient Filters with identical `(q_bits, r_bits)`
    /// without re-hashing any original keys.
    pub fn merge(a: &QuotientFilter, b: &QuotientFilter) -> QuotientFilter {
        assert_eq!(a.q_bits, b.q_bits);
        assert_eq!(a.r_bits, b.r_bits);
        let mut out = QuotientFilter::new(a.q_bits, a.r_bits, a.seed);

        let mut iter_a = a.iter_fingerprints();
        let mut iter_b = b.iter_fingerprints();
        let mut next_a = iter_a.next();
        let mut next_b = iter_b.next();

        while let (Some((qa, ra)), Some((qb, rb))) = (next_a, next_b) {
            if (qa, ra) < (qb, rb) {
                out.insert_fp(qa, ra);
                next_a = iter_a.next();
            } else if (qb, rb) < (qa, ra) {
                out.insert_fp(qb, rb);
                next_b = iter_b.next();
            } else {
                out.insert_fp(qa, ra);
                next_a = iter_a.next();
                next_b = iter_b.next();
            }
        }
        while let Some((qa, ra)) = next_a {
            out.insert_fp(qa, ra);
            next_a = iter_a.next();
        }
        while let Some((qb, rb)) = next_b {
            out.insert_fp(qb, rb);
            next_b = iter_b.next();
        }
        out
    }

    pub fn iter_fingerprints(&self) -> QFIter<'_> {
        // Find first empty slot so wrap-around clusters are traversed cleanly starting at a cluster boundary.
        let mut start = 0usize;
        for i in 0..self.capacity {
            if is_empty_slot(self.slots[i]) {
                start = i;
                break;
            }
        }
        QFIter {
            qf: self,
            cur_q: start,
            cur_s: start,
            visited_q: 0,
            in_run: false,
        }
    }

    /// SIMD128-accelerated summary & structural audit across all packed slots.
    pub fn simd_audit_and_verify(&self) -> Result<(u64, u32), u32> {
        let mut occ_cnt = 0usize;
        let mut run_starts = 0usize;
        let mut non_empty = 0usize;
        let simd_acc: u64;

        #[cfg(target_arch = "wasm32")]
        unsafe {
            let v_meta = u32x4_splat(META_MASK);
            let v_zero = u32x4_splat(0);
            let v_occ = u32x4_splat(BIT_OCCUPIED);
            let v_cont = u32x4_splat(BIT_CONTINUATION);
            let mut v_hash = u32x4_splat(0x9e3779b9);

            let mut i = 0usize;
            while i + 4 <= self.capacity {
                let v = v128_load(self.slots.as_ptr().add(i) as *const v128);
                let meta = v128_and(v, v_meta);
                let empty_mask = u32x4_eq(meta, v_zero);
                let ne_bits = (!i32x4_bitmask(empty_mask)) & 0xF;
                non_empty += ne_bits.count_ones() as usize;

                let occ_mask = u32x4_eq(v128_and(meta, v_occ), v_occ);
                occ_cnt += (i32x4_bitmask(occ_mask) & 0xF).count_ones() as usize;

                let cont_mask = u32x4_eq(v128_and(meta, v_cont), v_zero);
                let rs_bits = (!i32x4_bitmask(empty_mask)) & i32x4_bitmask(cont_mask) & 0xF;
                run_starts += rs_bits.count_ones() as usize;

                v_hash = u32x4_add(v128_xor(v_hash, v), u32x4_splat(0x85ebca6b));
                i += 4;
            }
            let lane0 = u32x4_extract_lane::<0>(v_hash) as u64;
            let lane1 = u32x4_extract_lane::<1>(v_hash) as u64;
            let lane2 = u32x4_extract_lane::<2>(v_hash) as u64;
            let lane3 = u32x4_extract_lane::<3>(v_hash) as u64;
            simd_acc = (lane0 ^ (lane2 << 17)) ^ ((lane1 ^ (lane3 << 13)) << 32);
        }

        #[cfg(not(target_arch = "wasm32"))]
        {
            for &s in &self.slots {
                if !is_empty_slot(s) {
                    non_empty += 1;
                    if !is_continuation(s) {
                        run_starts += 1;
                    }
                }
                if is_occupied(s) {
                    occ_cnt += 1;
                }
                simd_acc = simd_acc.wrapping_mul(1099511628211).wrapping_add(s as u64);
            }
        }

        if occ_cnt != run_starts {
            return Err(1);
        }
        if non_empty != self.count {
            return Err(2);
        }

        // Verify sorted order within every run
        let mut prev: Option<(usize, u32)> = None;
        for (q, r) in self.iter_fingerprints() {
            if let Some((pq, pr)) = prev {
                if q == pq && r <= pr {
                    return Err(3);
                }
            }
            prev = Some((q, r));
        }

        Ok((simd_acc, non_empty as u32))
    }
}

pub struct QFIter<'a> {
    qf: &'a QuotientFilter,
    cur_q: usize,
    cur_s: usize,
    visited_q: usize,
    in_run: bool,
}

impl<'a> Iterator for QFIter<'a> {
    type Item = (usize, u32);

    fn next(&mut self) -> Option<Self::Item> {
        loop {
            if self.in_run {
                let s = self.qf.slots[self.cur_s];
                let r = slot_rem(s);
                let q = self.cur_q;
                self.cur_s = self.qf.incr(self.cur_s);
                if !is_continuation(self.qf.slots[self.cur_s]) {
                    self.in_run = false;
                    self.cur_q = self.qf.incr(self.cur_q);
                    self.visited_q += 1;
                }
                return Some((q, r));
            }
            while self.visited_q < self.qf.capacity {
                if is_occupied(self.qf.slots[self.cur_q]) {
                    self.cur_s = self.qf.find_run_index(self.cur_q);
                    self.in_run = true;
                    break;
                }
                self.cur_q = self.qf.incr(self.cur_q);
                self.visited_q += 1;
            }
            if !self.in_run {
                return None;
            }
        }
    }
}
