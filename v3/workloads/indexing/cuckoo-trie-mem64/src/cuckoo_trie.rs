use byteorder::{ByteOrder, LittleEndian};
use xxhash_rust::xxh3::xxh3_64_with_seed;

#[link(wasm_import_module = "cuckoo64")]
extern "C" {
    fn ct64_reset(buckets: i64);
    fn ct64_reset_table_only(buckets: i64) -> i64;
    fn ct64_scratch_put_u64(word_idx: i32, val: i64);
    fn ct64_alloc_record(kind: i32, key_len: i32, f1: i64, f2: i64, f3: i64) -> i64;
    fn ct64_cmp_scratch_record(rec_off: i64, key_len: i32) -> i32;
    fn ct64_rec_get_kind(off: i64) -> i32;
    fn ct64_rec_set_kind(off: i64, v: i32);
    fn ct64_rec_get_key_len(off: i64) -> i32;
    fn ct64_rec_get_f1(off: i64) -> i64;
    fn ct64_rec_set_f1(off: i64, v: i64);
    fn ct64_rec_get_f2(off: i64) -> i64;
    fn ct64_rec_set_f2(off: i64, v: i64);
    fn ct64_rec_get_f3(off: i64) -> i64;
    fn ct64_rec_set_f3(off: i64, v: i64);
    fn ct64_rec_get_key_byte(off: i64, idx: i32) -> i32;
    fn ct64_probe_bucket(table_off: i64, bucket: i64, tag: i64, h1: i64, key_len: i32) -> i64;
    fn ct64_insert_slot(
        table_off: i64,
        mask: i64,
        tag: i64,
        h1: i64,
        h2: i64,
        rec: i64,
        b0: i64,
        b1: i64,
        b2: i64,
        b3: i64,
        max_kicks: i32,
    ) -> i32;
    fn ct64_slot_get_u64(slot_addr: i64, word: i32) -> i64;
    fn ct64_slot_set_u64(slot_addr: i64, word: i32, val: i64);
    fn ct64_walk_leaves_digest(head: i64, limit: i32) -> i64;
    fn ct64_get_evictions() -> i64;
    fn ct64_get_cycle_catches() -> i64;
    fn ct64_get_table_base() -> i64;
    fn ct64_get_arena_used() -> i64;
}

const KIND_DELETED: i32 = 0;
const KIND_LEAF: i32 = 1;
const KIND_INTERNAL: i32 = 2;

const SEED_H1_LEAF: u64 = 0x9E37_79B9_7F4A_7C15;
const SEED_H2_LEAF: u64 = 0xBF58_476D_1CE4_E5B9;
const SEED_H1_INT: u64 = 0x94D0_49BB_1331_11EB;
const SEED_H2_INT: u64 = 0xD6E8_FEB8_6659_FD93;

const MAX_CUCKOO_KICKS: i32 = 64;

#[inline]
fn write_scratch(key: &[u8]) {
    let mut i = 0usize;
    let mut widx = 0i32;
    while i + 8 <= key.len() {
        let w = LittleEndian::read_u64(&key[i..i + 8]);
        unsafe { ct64_scratch_put_u64(widx, w as i64) };
        i += 8;
        widx += 1;
    }
    if i < key.len() {
        let mut buf = [0u8; 8];
        let rem = key.len() - i;
        buf[..rem].copy_from_slice(&key[i..]);
        let w = LittleEndian::read_u64(&buf);
        unsafe { ct64_scratch_put_u64(widx, w as i64) };
    }
}

#[inline]
fn hash_key(key: &[u8], is_leaf: bool) -> (u64, u64, u64) {
    let (s1, s2) = if is_leaf {
        (SEED_H1_LEAF, SEED_H2_LEAF)
    } else {
        (SEED_H1_INT, SEED_H2_INT)
    };
    let h1 = xxh3_64_with_seed(key, s1);
    let h2 = xxh3_64_with_seed(key, s2);
    let mut tag = (h1 & !0xFFu64) | (((key.len().min(127) as u64) << 1) | (is_leaf as u64));
    if tag == 0 {
        tag = 0x100 | (is_leaf as u64);
    }
    (tag, h1, h2)
}

#[inline]
fn cmp_key_with_rec(key: &[u8], rec_off: i64) -> core::cmp::Ordering {
    write_scratch(key);
    let c = unsafe { ct64_cmp_scratch_record(rec_off, key.len() as i32) };
    if c < 0 {
        core::cmp::Ordering::Less
    } else if c > 0 {
        core::cmp::Ordering::Greater
    } else {
        core::cmp::Ordering::Equal
    }
}

#[inline]
fn read_rec_key(rec_off: i64, out: &mut Vec<u8>) {
    let klen = unsafe { ct64_rec_get_key_len(rec_off) } as usize;
    out.clear();
    out.reserve(klen);
    for i in 0..klen {
        let b = unsafe { ct64_rec_get_key_byte(rec_off, i as i32) } as u8;
        out.push(b);
    }
}

pub struct CuckooTrieStats {
    pub num_keys: usize,
    pub num_internal: usize,
    pub num_buckets: u64,
    pub evictions: u64,
    pub cycle_catches: u64,
    pub rehashes: u32,
    pub arena_used: u64,
    pub leaf_chain_digest: u64,
}

pub struct CuckooTrie64 {
    table_off: i64,
    num_buckets: u64,
    mask: u64,
    head_leaf: i64,
    tail_leaf: i64,
    num_keys: usize,
    num_internal: usize,
    rehashes: u32,
}

impl CuckooTrie64 {
    pub fn new(initial_buckets: u64) -> Self {
        let buckets = initial_buckets.next_power_of_two().max(64);
        unsafe { ct64_reset(buckets as i64) };
        let table_off = unsafe { ct64_get_table_base() };
        Self {
            table_off,
            num_buckets: buckets,
            mask: buckets - 1,
            head_leaf: 0,
            tail_leaf: 0,
            num_keys: 0,
            num_internal: 0,
            rehashes: 0,
        }
    }

    fn probe_slot_with_scratch(&self, key: &[u8], is_leaf: bool) -> i64 {
        let (tag, h1, h2) = hash_key(key, is_leaf);
        let b1 = (h1 & self.mask) as i64;
        let s1 = unsafe {
            ct64_probe_bucket(self.table_off, b1, tag as i64, h1 as i64, key.len() as i32)
        };
        if s1 != 0 {
            return s1;
        }
        let b2 = (h2 & self.mask) as i64;
        if b2 != b1 {
            return unsafe {
                ct64_probe_bucket(self.table_off, b2, tag as i64, h1 as i64, key.len() as i32)
            };
        }
        0
    }

    #[inline]
    fn probe_slot(&self, key: &[u8], is_leaf: bool) -> i64 {
        write_scratch(key);
        self.probe_slot_with_scratch(key, is_leaf)
    }

    fn insert_slot_or_rehash(
        &mut self,
        tag: u64,
        h1: u64,
        h2: u64,
        rec_off: i64,
        b0: u64,
        b1: u64,
        b2: u64,
        b3: u64,
    ) {
        let rc = unsafe {
            ct64_insert_slot(
                self.table_off,
                self.mask as i64,
                tag as i64,
                h1 as i64,
                h2 as i64,
                rec_off,
                b0 as i64,
                b1 as i64,
                b2 as i64,
                b3 as i64,
                MAX_CUCKOO_KICKS,
            )
        };
        if rc == 1 {
            return;
        }
        // Cuckoo cycle caught by Wasm 3.0 exception: grow bucket table and rehash
        let mut target_buckets = self.num_buckets * 2;
        loop {
            let old_table_off = self.table_off;
            let old_buckets = self.num_buckets;
            let new_table_off = unsafe { ct64_reset_table_only(target_buckets as i64) };
            let new_mask = target_buckets - 1;
            self.rehashes += 1;

            let mut ok = true;
            for b in 0..old_buckets {
                for s in 0..4 {
                    let saddr = old_table_off + ((b * 256 + (s as u64) * 64) as i64);
                    let st_tag = unsafe { ct64_slot_get_u64(saddr, 0) };
                    if st_tag == 0 {
                        continue;
                    }
                    let st_h1 = unsafe { ct64_slot_get_u64(saddr, 1) };
                    let st_h2 = unsafe { ct64_slot_get_u64(saddr, 2) };
                    let st_rec = unsafe { ct64_slot_get_u64(saddr, 3) };
                    let st_b0 = unsafe { ct64_slot_get_u64(saddr, 4) };
                    let st_b1 = unsafe { ct64_slot_get_u64(saddr, 5) };
                    let st_b2 = unsafe { ct64_slot_get_u64(saddr, 6) };
                    let st_b3 = unsafe { ct64_slot_get_u64(saddr, 7) };
                    let ins = unsafe {
                        ct64_insert_slot(
                            new_table_off,
                            new_mask as i64,
                            st_tag,
                            st_h1,
                            st_h2,
                            st_rec,
                            st_b0,
                            st_b1,
                            st_b2,
                            st_b3,
                            MAX_CUCKOO_KICKS,
                        )
                    };
                    if ins != 1 {
                        ok = false;
                        break;
                    }
                }
                if !ok {
                    break;
                }
            }
            if ok {
                let ins_new = unsafe {
                    ct64_insert_slot(
                        new_table_off,
                        new_mask as i64,
                        tag as i64,
                        h1 as i64,
                        h2 as i64,
                        rec_off,
                        b0 as i64,
                        b1 as i64,
                        b2 as i64,
                        b3 as i64,
                        MAX_CUCKOO_KICKS,
                    )
                };
                if ins_new == 1 {
                    self.table_off = new_table_off;
                    self.num_buckets = target_buckets;
                    self.mask = new_mask;
                    return;
                }
            }
            target_buckets *= 2;
        }
    }

    pub fn get(&self, key: &[u8]) -> Option<u64> {
        let slot = self.probe_slot(key, true);
        if slot == 0 {
            return None;
        }
        let rec = unsafe { ct64_slot_get_u64(slot, 3) };
        if rec == 0 || unsafe { ct64_rec_get_kind(rec) } != KIND_LEAF {
            return None;
        }
        Some(unsafe { ct64_rec_get_f1(rec) } as u64)
    }

    /// Binary search longest prefix of `key` present as an internal trie node in the Cuckoo table.
    /// Returns `(lcp_len, slot_addr, rec_off)` if at least root `""` exists.
    fn longest_prefix(&self, key: &[u8]) -> Option<(usize, i64, i64)> {
        let root_slot = self.probe_slot(&[], false);
        if root_slot == 0 {
            return None;
        }
        let root_rec = unsafe { ct64_slot_get_u64(root_slot, 3) };
        let mut best = (0usize, root_slot, root_rec);
        let mut lo = 1usize;
        let mut hi = key.len();
        while lo <= hi {
            let mid = lo + (hi - lo) / 2;
            let slot = self.probe_slot(&key[..mid], false);
            if slot != 0 {
                let rec = unsafe { ct64_slot_get_u64(slot, 3) };
                best = (mid, slot, rec);
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        Some(best)
    }

    #[inline]
    fn read_bitmap(slot_addr: i64) -> [u64; 4] {
        unsafe {
            [
                ct64_slot_get_u64(slot_addr, 4) as u64,
                ct64_slot_get_u64(slot_addr, 5) as u64,
                ct64_slot_get_u64(slot_addr, 6) as u64,
                ct64_slot_get_u64(slot_addr, 7) as u64,
            ]
        }
    }

    fn bitmap_prev_bit(bm: &[u64; 4], ch: u8) -> Option<u8> {
        let idx = (ch >> 6) as usize;
        let bit = ch & 63;
        let mask = if bit == 0 { 0 } else { (1u64 << bit) - 1 };
        let w = bm[idx] & mask;
        if w != 0 {
            let b = 63 - w.leading_zeros() as u8;
            return Some(((idx as u8) << 6) | b);
        }
        for i in (0..idx).rev() {
            if bm[i] != 0 {
                let b = 63 - bm[i].leading_zeros() as u8;
                return Some(((i as u8) << 6) | b);
            }
        }
        None
    }

    fn bitmap_next_bit(bm: &[u64; 4], ch: u8) -> Option<u8> {
        let idx = (ch >> 6) as usize;
        let bit = ch & 63;
        let mask = if bit == 63 { 0 } else { !((1u64 << (bit + 1)) - 1) };
        let w = bm[idx] & mask;
        if w != 0 {
            let b = w.trailing_zeros() as u8;
            return Some(((idx as u8) << 6) | b);
        }
        for i in (idx + 1)..4 {
            if bm[i] != 0 {
                let b = bm[i].trailing_zeros() as u8;
                return Some(((i as u8) << 6) | b);
            }
        }
        None
    }

    /// Find an approximate anchor leaf near `key` using the Cuckoo Trie longest prefix + 256-bit jump bitmap,
    /// then settle to exact predecessor leaf (greatest leaf <= key) or None if key < head_leaf.
    fn find_anchor_leaf(&self, key: &[u8]) -> i64 {
        if self.head_leaf == 0 {
            return 0;
        }
        let mut anchor = self.head_leaf;
        if let Some((lcp, slot_addr, rec_off)) = self.longest_prefix(key) {
            let bm = Self::read_bitmap(slot_addr);
            if lcp < key.len() {
                let ch = key[lcp];
                if let Some(prev_c) = Self::bitmap_prev_bit(&bm, ch) {
                    let mut pbuf = Vec::with_capacity(lcp + 1);
                    pbuf.extend_from_slice(&key[..lcp]);
                    pbuf.push(prev_c);
                    let cslot = self.probe_slot(&pbuf, false);
                    if cslot != 0 {
                        let crec = unsafe { ct64_slot_get_u64(cslot, 3) };
                        let max_l = unsafe { ct64_rec_get_f2(crec) };
                        if max_l != 0 {
                            anchor = max_l;
                        }
                    }
                } else if let Some(next_c) = Self::bitmap_next_bit(&bm, ch) {
                    let mut pbuf = Vec::with_capacity(lcp + 1);
                    pbuf.extend_from_slice(&key[..lcp]);
                    pbuf.push(next_c);
                    let cslot = self.probe_slot(&pbuf, false);
                    if cslot != 0 {
                        let crec = unsafe { ct64_slot_get_u64(cslot, 3) };
                        let min_l = unsafe { ct64_rec_get_f1(crec) };
                        if min_l != 0 {
                            anchor = min_l;
                        }
                    }
                } else {
                    let min_l = unsafe { ct64_rec_get_f1(rec_off) };
                    if min_l != 0 {
                        anchor = min_l;
                    }
                }
            } else {
                let min_l = unsafe { ct64_rec_get_f1(rec_off) };
                if min_l != 0 {
                    anchor = min_l;
                }
            }
        }
        anchor
    }

    fn settle_lower_bound(&self, key: &[u8]) -> i64 {
        if self.head_leaf == 0 {
            return 0;
        }
        let mut cur = self.find_anchor_leaf(key);
        write_scratch(key);
        // Step backward while prev_leaf >= key
        loop {
            let cmp = unsafe { ct64_cmp_scratch_record(cur, key.len() as i32) };
            if cmp <= 0 {
                let prev = unsafe { ct64_rec_get_f2(cur) };
                if prev == 0 {
                    return cur;
                }
                let pcmp = unsafe { ct64_cmp_scratch_record(prev, key.len() as i32) };
                if pcmp > 0 {
                    return cur;
                }
                cur = prev;
            } else {
                let next = unsafe { ct64_rec_get_f3(cur) };
                if next == 0 {
                    return 0;
                }
                cur = next;
            }
        }
    }

    /// Insert or update `(key, value)`. Returns `true` if a new key was inserted.
    pub fn insert(&mut self, key: &[u8], value: u64) -> bool {
        // 1. Check if leaf already exists
        let existing_slot = self.probe_slot(key, true);
        if existing_slot != 0 {
            let rec = unsafe { ct64_slot_get_u64(existing_slot, 3) };
            if rec != 0 && unsafe { ct64_rec_get_kind(rec) } == KIND_LEAF {
                unsafe { ct64_rec_set_f1(rec, value as i64) };
                return false;
            }
        }

        // 2. Find successor leaf BEFORE modifying trie structure
        let succ = self.settle_lower_bound(key);

        // 3. Allocate leaf record in memory64 arena
        write_scratch(key);
        let leaf_rec = unsafe { ct64_alloc_record(KIND_LEAF, key.len() as i32, value as i64, 0, 0) };

        // 4. Splice into sorted doubly-linked leaf ring
        if self.head_leaf == 0 {
            self.head_leaf = leaf_rec;
            self.tail_leaf = leaf_rec;
        } else if succ == 0 {
            let old_tail = self.tail_leaf;
            unsafe {
                ct64_rec_set_f3(old_tail, leaf_rec);
                ct64_rec_set_f2(leaf_rec, old_tail);
            }
            self.tail_leaf = leaf_rec;
        } else {
            let prev = unsafe { ct64_rec_get_f2(succ) };
            unsafe {
                ct64_rec_set_f3(leaf_rec, succ);
                ct64_rec_set_f2(leaf_rec, prev);
                ct64_rec_set_f2(succ, leaf_rec);
                if prev != 0 {
                    ct64_rec_set_f3(prev, leaf_rec);
                } else {
                    self.head_leaf = leaf_rec;
                }
            }
        }

        // 5. Insert leaf into flat Cuckoo hash table
        let (ltag, lh1, lh2) = hash_key(key, true);
        self.insert_slot_or_rehash(ltag, lh1, lh2, leaf_rec, 0, 0, 0, 0);
        self.num_keys += 1;

        // 6. Update / create internal prefix nodes for 0..=key.len()
        for plen in 0..=key.len() {
            let prefix = &key[..plen];
            let pslot = self.probe_slot(prefix, false);
            if pslot != 0 {
                let prec = unsafe { ct64_slot_get_u64(pslot, 3) };
                if plen < key.len() {
                    let next_b = key[plen];
                    let word_i = 4 + ((next_b >> 6) as i32);
                    let cur_w = unsafe { ct64_slot_get_u64(pslot, word_i) } as u64;
                    let new_w = cur_w | (1u64 << (next_b & 63));
                    if new_w != cur_w {
                        unsafe {
                            ct64_slot_set_u64(pslot, word_i, new_w as i64);
                            let cc = ct64_rec_get_f3(prec);
                            ct64_rec_set_f3(prec, cc + 1);
                        }
                    }
                }
                // Update min_leaf_off / max_leaf_off jump pointers
                let cur_min = unsafe { ct64_rec_get_f1(prec) };
                if cur_min == 0 || cmp_key_with_rec(key, cur_min) == core::cmp::Ordering::Less {
                    unsafe { ct64_rec_set_f1(prec, leaf_rec) };
                }
                let cur_max = unsafe { ct64_rec_get_f2(prec) };
                if cur_max == 0 || cmp_key_with_rec(key, cur_max) == core::cmp::Ordering::Greater {
                    unsafe { ct64_rec_set_f2(prec, leaf_rec) };
                }
            } else {
                write_scratch(prefix);
                let init_cc = if plen < key.len() { 1i64 } else { 0i64 };
                let prec = unsafe {
                    ct64_alloc_record(KIND_INTERNAL, plen as i32, leaf_rec, leaf_rec, init_cc)
                };
                let mut bm = [0u64; 4];
                if plen < key.len() {
                    let next_b = key[plen];
                    bm[(next_b >> 6) as usize] |= 1u64 << (next_b & 63);
                }
                let (ptag, ph1, ph2) = hash_key(prefix, false);
                self.insert_slot_or_rehash(ptag, ph1, ph2, prec, bm[0], bm[1], bm[2], bm[3]);
                self.num_internal += 1;
            }
        }

        true
    }

    pub fn delete(&mut self, key: &[u8]) -> bool {
        let slot = self.probe_slot(key, true);
        if slot == 0 {
            return false;
        }
        let rec = unsafe { ct64_slot_get_u64(slot, 3) };
        if rec == 0 || unsafe { ct64_rec_get_kind(rec) } != KIND_LEAF {
            return false;
        }
        let prev = unsafe { ct64_rec_get_f2(rec) };
        let next = unsafe { ct64_rec_get_f3(rec) };
        unsafe {
            if prev != 0 {
                ct64_rec_set_f3(prev, next);
            } else {
                self.head_leaf = next;
            }
            if next != 0 {
                ct64_rec_set_f2(next, prev);
            } else {
                self.tail_leaf = prev;
            }
            ct64_rec_set_kind(rec, KIND_DELETED);
            ct64_slot_set_u64(slot, 0, 0);
        }
        // Repair min/max jump pointers on ancestors if they pointed to `rec`
        for plen in 0..=key.len() {
            let pslot = self.probe_slot(&key[..plen], false);
            if pslot != 0 {
                let prec = unsafe { ct64_slot_get_u64(pslot, 3) };
                if unsafe { ct64_rec_get_f1(prec) } == rec {
                    unsafe { ct64_rec_set_f1(prec, next) };
                }
                if unsafe { ct64_rec_get_f2(prec) } == rec {
                    unsafe { ct64_rec_set_f2(prec, prev) };
                }
            }
        }
        self.num_keys -= 1;
        true
    }

    pub fn lower_bound(&self, key: &[u8], out_key: &mut Vec<u8>) -> Option<u64> {
        let rec = self.settle_lower_bound(key);
        if rec == 0 {
            return None;
        }
        read_rec_key(rec, out_key);
        Some(unsafe { ct64_rec_get_f1(rec) } as u64)
    }

    pub fn range_scan(&self, lo: &[u8], hi: &[u8], limit: usize) -> (usize, u64) {
        let mut cur = self.settle_lower_bound(lo);
        let mut count = 0usize;
        let mut hash = 14695981039346656037u64;
        write_scratch(hi);
        while cur != 0 && count < limit {
            let cmp_hi = unsafe { ct64_cmp_scratch_record(cur, hi.len() as i32) };
            // scratch(hi) < cur => cur > hi -> stop
            if cmp_hi < 0 {
                break;
            }
            if unsafe { ct64_rec_get_kind(cur) } == KIND_LEAF {
                let val = unsafe { ct64_rec_get_f1(cur) } as u64;
                hash = (hash ^ val).wrapping_mul(1099511628211);
                count += 1;
            }
            cur = unsafe { ct64_rec_get_f3(cur) };
        }
        (count, hash)
    }

    pub fn stats(&self) -> CuckooTrieStats {
        let digest = unsafe { ct64_walk_leaves_digest(self.head_leaf, (self.num_keys + 4) as i32) } as u64;
        CuckooTrieStats {
            num_keys: self.num_keys,
            num_internal: self.num_internal,
            num_buckets: self.num_buckets,
            evictions: unsafe { ct64_get_evictions() } as u64,
            cycle_catches: unsafe { ct64_get_cycle_catches() } as u64,
            rehashes: self.rehashes,
            arena_used: unsafe { ct64_get_arena_used() } as u64,
            leaf_chain_digest: digest,
        }
    }
}
