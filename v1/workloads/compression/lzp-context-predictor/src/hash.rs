#[inline(always)]
fn get_u8(s: &[u8], i: usize) -> u8 {
    // SAFETY: Caller checks i < s.len()
    unsafe { *s.get_unchecked(i) }
}

pub fn crc32_update(crc: u32, data: &[u8]) -> u32 {
    let mut c = !crc;
    let mut i = 0;
    while i < data.len() {
        c ^= get_u8(data, i) as u32;
        let mut bit = 0;
        while bit < 8 {
            let mask = (c & 1).wrapping_neg();
            c = (c >> 1) ^ (0xEDB8_8320 & mask);
            bit += 1;
        }
        i += 1;
    }
    !c
}

pub fn fnv1a_update(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0;
    while i < data.len() {
        h ^= get_u8(data, i) as u64;
        h = h.wrapping_mul(1099511628211);
        i += 1;
    }
    h
}
