#[link(wasm_import_module = "apng_slabs")]
extern "C" {
    pub fn slab_reset();
    pub fn slab_zlib_write_from_m0(slab_off: u32, m0_ptr: u32, len: u32);
    pub fn slab_zlib_read_to_m0(m0_ptr: u32, slab_off: u32, len: u32);
    pub fn slab_frame_write_from_m0(slab_off: u32, m0_ptr: u32, len: u32);
    pub fn slab_frame_read_to_m0(m0_ptr: u32, slab_off: u32, len: u32);
    pub fn slab_frame_copy(dst_off: u32, src_off: u32, len: u32);
    pub fn slab_frame_clear_rect(base_off: u32, cw: u32, rx: u32, ry: u32, rw: u32, rh: u32);
    pub fn slab_frame_hash(base_off: u32, len: u32) -> u64;
}

pub const CANVAS_SLAB_OFF: u32 = 0;
pub const PREV_SLAB_OFF: u32 = 65536;
