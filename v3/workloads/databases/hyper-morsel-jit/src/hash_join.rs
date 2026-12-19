// Cache-conscious Open-Addressed Hash Table for Morsel Join

use xxhash_rust::xxh3::xxh3_64;

pub struct JoinHashTable {
    pub keys: Vec<i64>,
    pub vals: Vec<i64>,
    pub mask: u32,
    pub count: usize,
}

impl JoinHashTable {
    pub fn build(orderkeys: &[i64], custkeys: &[i64], filter_seg: Option<(&[u8], u8)>) -> Self {
        let cap = (orderkeys.len() * 2).next_power_of_two().max(64);
        let mask = (cap - 1) as u32;
        let mut keys = vec![-1i64; cap];
        let mut vals = vec![0i64; cap];
        let mut count = 0usize;

        for i in 0..orderkeys.len() {
            if let Some((segs, want)) = filter_seg {
                if segs[i] != want {
                    continue;
                }
            }
            let k = orderkeys[i];
            let v = custkeys[i];
            let mut slot = ((k as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) >> 32) as usize & (mask as usize);
            while keys[slot] != -1 {
                slot = (slot + 1) & (mask as usize);
            }
            keys[slot] = k;
            vals[slot] = v;
            count += 1;
        }

        Self { keys, vals, mask, count }
    }

    pub fn digest(&self) -> u64 {
        let mut h = (self.count as u64).wrapping_mul(0x517C_C1B7_2722_0A95);
        for chunk in self.keys.chunks(128) {
            let bytes = unsafe {
                core::slice::from_raw_parts(chunk.as_ptr() as *const u8, chunk.len() * 8)
            };
            h ^= xxh3_64(bytes);
            h = h.rotate_left(7);
        }
        h
    }
}
