#[link(wasm_import_module = "chd64")]
extern "C" {
    fn chd64_reset();
    fn chd64_store_seed(bucket: i32, seed: i32);
    fn chd64_load_seed(bucket: i32) -> i32;
    fn chd64_store_slot(slot: i32, fp64: i64, target_id: i32, status: i32);
    fn chd64_probe_slot(slot: i32, expected_fp: i64) -> i64;
    fn chd64_sum_slots(n: i32) -> i64;
}

#[inline]
pub fn reset() {
    unsafe { chd64_reset() }
}

#[inline]
pub fn store_seed(bucket: u32, seed: u32) {
    unsafe { chd64_store_seed(bucket as i32, seed as i32) }
}

#[inline]
pub fn load_seed(bucket: u32) -> u32 {
    unsafe { chd64_load_seed(bucket as i32) as u32 }
}

#[inline]
pub fn store_slot(slot: u32, fp64: u64, target_id: u32, status: u16) {
    unsafe { chd64_store_slot(slot as i32, fp64 as i64, target_id as i32, status as i32) }
}

#[inline]
pub fn probe_slot(slot: u32, expected_fp: u64) -> Option<(u32, u16)> {
    let packed = unsafe { chd64_probe_slot(slot as i32, expected_fp as i64) };
    if packed < 0 {
        None
    } else {
        let u = packed as u64;
        Some(((u >> 32) as u32, (u & 0xFFFF) as u16))
    }
}

#[inline]
pub fn sum_slots(n: u32) -> u64 {
    unsafe { chd64_sum_slots(n as i32) as u64 }
}
