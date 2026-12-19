use core::arch::wasm32::*;
use core::cmp::Ordering;
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

pub type Key16 = [u8; 16];

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
#[repr(u8)]
pub enum EntryType {
    Put = 1,
    MergeAdd = 2,
    Tombstone = 3,
}

#[derive(Clone, PartialEq, Eq)]
pub struct InternalEntry {
    pub key: Key16,
    pub seq: u64,
    pub typ: EntryType,
    pub val: SmallVec<[u8; 24]>,
}

#[inline]
pub fn simd_cmp_key16(a: &Key16, b: &Key16) -> Ordering {
    // Compare 16-byte keys big-endian lexicographically using SIMD128 byte equality mask
    let va = unsafe { v128_load(a.as_ptr() as *const v128) };
    let vb = unsafe { v128_load(b.as_ptr() as *const v128) };
    let eq = u8x16_eq(va, vb);
    let mask = i8x16_bitmask(eq) as u32;
    let diff = (!mask) & 0xFFFF;
    if diff == 0 {
        return Ordering::Equal;
    }
    let idx = diff.trailing_zeros() as usize;
    a[idx].cmp(&b[idx])
}

#[derive(Clone)]
pub struct BloomFilter {
    bits: Vec<u64>,
    num_bits: usize,
    k_probes: u32,
}

impl BloomFilter {
    pub fn build(keys: &[Key16]) -> Self {
        let n = keys.len().max(1);
        let target_bits = (n * 10).max(64);
        let words = (target_bits + 63) / 64;
        let num_bits = words * 64;
        let mut bits = vec![0u64; words];
        let k_probes = 7;

        for k in keys {
            let h1 = xxh64(k, 0x9E37_79B9_7F4A_7C15);
            let h2 = h1.rotate_left(31) ^ 0xBF58_476D_1CE4_E5B9;
            for p in 0..k_probes {
                let bit = (h1.wrapping_add((p as u64).wrapping_mul(h2)) as usize) % num_bits;
                bits[bit >> 6] |= 1u64 << (bit & 63);
            }
        }
        Self {
            bits,
            num_bits,
            k_probes,
        }
    }

    #[inline]
    pub fn may_contain(&self, key: &Key16) -> bool {
        let h1 = xxh64(key, 0x9E37_79B9_7F4A_7C15);
        let h2 = h1.rotate_left(31) ^ 0xBF58_476D_1CE4_E5B9;
        for p in 0..self.k_probes {
            let bit = (h1.wrapping_add((p as u64).wrapping_mul(h2)) as usize) % self.num_bits;
            if (self.bits[bit >> 6] & (1u64 << (bit & 63))) == 0 {
                return false;
            }
        }
        true
    }
}

#[derive(Clone)]
pub struct BlockHandle {
    pub max_key: Key16,
    pub compressed: Vec<u8>,
    pub crc32: u32,
}

#[derive(Clone)]
pub struct SstFile {
    pub file_id: u64,
    pub level: usize,
    pub min_key: Key16,
    pub max_key: Key16,
    pub smallest_seq: u64,
    pub largest_seq: u64,
    pub raw_bytes: usize,
    pub comp_bytes: usize,
    pub num_entries: usize,
    pub num_tombstones: usize,
    pub bloom: BloomFilter,
    pub blocks: Vec<BlockHandle>,
}

const TARGET_BLOCK_RAW: usize = 1024;

fn encode_block(entries: &[InternalEntry]) -> BlockHandle {
    let mut raw = Vec::with_capacity(entries.len() * 32);
    for e in entries {
        raw.extend_from_slice(&e.key);
        raw.extend_from_slice(&e.seq.to_le_bytes());
        raw.push(e.typ as u8);
        raw.extend_from_slice(&(e.val.len() as u16).to_le_bytes());
        raw.extend_from_slice(&e.val);
    }
    let crc32 = crc32fast::hash(&raw);
    let compressed = lz4_flex::block::compress_prepend_size(&raw);
    let max_key = entries.last().unwrap().key;
    BlockHandle {
        max_key,
        compressed,
        crc32,
    }
}

fn decode_block(bh: &BlockHandle) -> Vec<InternalEntry> {
    let raw = lz4_flex::block::decompress_size_prepended(&bh.compressed)
        .expect("lz4 block decompress failed");
    assert_eq!(crc32fast::hash(&raw), bh.crc32, "sst block crc32 mismatch");

    let mut out = Vec::new();
    let mut pos = 0usize;
    while pos < raw.len() {
        let mut key = [0u8; 16];
        key.copy_from_slice(&raw[pos..pos + 16]);
        pos += 16;
        let seq = u64::from_le_bytes(raw[pos..pos + 8].try_into().unwrap());
        pos += 8;
        let typ = match raw[pos] {
            1 => EntryType::Put,
            2 => EntryType::MergeAdd,
            _ => EntryType::Tombstone,
        };
        pos += 1;
        let vlen = u16::from_le_bytes(raw[pos..pos + 2].try_into().unwrap()) as usize;
        pos += 2;
        let mut val = SmallVec::new();
        val.extend_from_slice(&raw[pos..pos + vlen]);
        pos += vlen;
        out.push(InternalEntry { key, seq, typ, val });
    }
    out
}

impl SstFile {
    pub fn build_from_sorted(file_id: u64, level: usize, entries: &[InternalEntry]) -> Self {
        assert!(!entries.is_empty());
        let min_key = entries.first().unwrap().key;
        let max_key = entries.last().unwrap().key;
        let mut smallest_seq = u64::MAX;
        let mut largest_seq = 0u64;
        let mut raw_bytes = 0usize;
        let mut num_tombstones = 0usize;
        let mut bloom_keys: Vec<Key16> = Vec::with_capacity(entries.len());

        for e in entries {
            smallest_seq = smallest_seq.min(e.seq);
            largest_seq = largest_seq.max(e.seq);
            raw_bytes += 16 + 8 + 3 + e.val.len();
            if e.typ == EntryType::Tombstone {
                num_tombstones += 1;
            }
            if bloom_keys.last() != Some(&e.key) {
                bloom_keys.push(e.key);
            }
        }

        let bloom = BloomFilter::build(&bloom_keys);
        let mut blocks = Vec::new();
        let mut start = 0usize;
        let mut cur_raw = 0usize;
        for (i, e) in entries.iter().enumerate() {
            cur_raw += 27 + e.val.len();
            if cur_raw >= TARGET_BLOCK_RAW || i + 1 == entries.len() {
                blocks.push(encode_block(&entries[start..=i]));
                start = i + 1;
                cur_raw = 0;
            }
        }
        let comp_bytes = blocks.iter().map(|b| b.compressed.len() + 20).sum::<usize>()
            + bloom.bits.len() * 8;

        Self {
            file_id,
            level,
            min_key,
            max_key,
            smallest_seq,
            largest_seq,
            raw_bytes,
            comp_bytes,
            num_entries: entries.len(),
            num_tombstones,
            bloom,
            blocks,
        }
    }

    pub fn decode_all(&self) -> Vec<InternalEntry> {
        let mut all = Vec::with_capacity(self.num_entries);
        for bh in &self.blocks {
            all.extend(decode_block(bh));
        }
        all
    }

    pub fn overlaps(&self, min_k: &Key16, max_k: &Key16) -> bool {
        simd_cmp_key16(&self.max_key, min_k) != Ordering::Less
            && simd_cmp_key16(&self.min_key, max_k) != Ordering::Greater
    }

    pub fn get_versions(&self, key: &Key16, out: &mut SmallVec<[InternalEntry; 4]>) {
        if simd_cmp_key16(key, &self.min_key) == Ordering::Less
            || simd_cmp_key16(key, &self.max_key) == Ordering::Greater
        {
            return;
        }
        if !self.bloom.may_contain(key) {
            return;
        }
        // Binary search block index by max_key
        let bidx = self
            .blocks
            .partition_point(|b| simd_cmp_key16(&b.max_key, key) == Ordering::Less);
        for b in &self.blocks[bidx..] {
            let entries = decode_block(b);
            for e in entries {
                match simd_cmp_key16(&e.key, key) {
                    Ordering::Equal => out.push(e),
                    Ordering::Greater => return,
                    Ordering::Less => {}
                }
            }
            if simd_cmp_key16(&b.max_key, key) == Ordering::Greater {
                break;
            }
        }
    }
}
