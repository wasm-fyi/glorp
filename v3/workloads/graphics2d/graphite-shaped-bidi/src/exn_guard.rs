#[link(wasm_import_module = "exn_guard")]
extern "C" {
    fn exn_reset();
    fn guard_bidi_depth(depth: i32, max_depth: i32) -> i32;
    fn guard_gsub_step(steps: i32, limit: i32) -> i32;
    fn guard_otf_slice(offset: i32, len: i32, buf_len: i32) -> i32;
    fn guard_cluster_budget(glyphs: i32, budget: i32) -> i32;
    fn exn_telemetry_digest() -> u64;
}

#[inline]
pub fn reset() {
    unsafe { exn_reset() }
}

#[inline]
pub fn check_bidi_depth(depth: i32, max_depth: i32) -> i32 {
    unsafe { guard_bidi_depth(depth, max_depth) }
}

#[inline]
pub fn check_gsub_step(steps: u32, limit: u32) -> bool {
    unsafe { guard_gsub_step(steps as i32, limit as i32) != 0 }
}

#[inline]
pub fn check_otf_slice(offset: usize, len: usize, buf_len: usize) -> bool {
    unsafe { guard_otf_slice(offset as i32, len as i32, buf_len as i32) != 0 }
}

#[inline]
pub fn check_cluster_budget(glyphs: usize, budget: usize) -> usize {
    unsafe { guard_cluster_budget(glyphs as i32, budget as i32) as usize }
}

#[inline]
pub fn telemetry_digest() -> u64 {
    unsafe { exn_telemetry_digest() }
}
