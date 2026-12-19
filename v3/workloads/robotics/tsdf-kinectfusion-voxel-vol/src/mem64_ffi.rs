//! FFI bridge to the Wasm 3.0 Memory64 8x8x8 TSDF Voxel Volume slab (`tsdf_mem64.wat`).

#[link(wasm_import_module = "tsdf64")]
extern "C" {
    fn tsdf64_reset();
    fn tsdf64_find_chunk(cx: i32, cy: i32, cz: i32) -> i32;
    fn tsdf64_get_or_alloc_chunk(cx: i32, cy: i32, cz: i32) -> i32;
    fn tsdf64_chunk_count() -> i32;
    fn tsdf64_chunk_coord(cid: i32, axis: i32) -> i32;
    fn tsdf64_read_tsdf(cid: i32, local_idx: i32) -> f32;
    fn tsdf64_read_weight(cid: i32, local_idx: i32) -> i32;
    fn tsdf64_read_luma(cid: i32, local_idx: i32) -> i32;
    fn tsdf64_fuse_quad(
        cid: i32,
        base_idx: i32,
        sdf0: f32,
        sdf1: f32,
        sdf2: f32,
        sdf3: f32,
        w0: f32,
        w1: f32,
        w2: f32,
        w3: f32,
        luma0: i32,
        luma1: i32,
        luma2: i32,
        luma3: i32,
    );
}

#[inline]
pub fn reset() {
    unsafe { tsdf64_reset() }
}

#[inline]
pub fn find_chunk(cx: i32, cy: i32, cz: i32) -> i32 {
    unsafe { tsdf64_find_chunk(cx, cy, cz) }
}

#[inline]
pub fn get_or_alloc_chunk(cx: i32, cy: i32, cz: i32) -> i32 {
    unsafe { tsdf64_get_or_alloc_chunk(cx, cy, cz) }
}

#[inline]
pub fn chunk_count() -> i32 {
    unsafe { tsdf64_chunk_count() }
}

#[inline]
pub fn chunk_coord(cid: i32) -> (i32, i32, i32) {
    unsafe {
        (
            tsdf64_chunk_coord(cid, 0),
            tsdf64_chunk_coord(cid, 1),
            tsdf64_chunk_coord(cid, 2),
        )
    }
}

#[inline]
pub fn read_tsdf(cid: i32, local_idx: i32) -> f32 {
    unsafe { tsdf64_read_tsdf(cid, local_idx) }
}

#[inline]
pub fn read_weight(cid: i32, local_idx: i32) -> u16 {
    unsafe { tsdf64_read_weight(cid, local_idx) as u16 }
}

#[inline]
pub fn read_luma(cid: i32, local_idx: i32) -> u8 {
    unsafe { tsdf64_read_luma(cid, local_idx) as u8 }
}

#[inline]
pub fn fuse_quad(
    cid: i32,
    base_idx: i32,
    sdfs: [f32; 4],
    ws: [f32; 4],
    lumas: [i32; 4],
) {
    unsafe {
        tsdf64_fuse_quad(
            cid, base_idx,
            sdfs[0], sdfs[1], sdfs[2], sdfs[3],
            ws[0], ws[1], ws[2], ws[3],
            lumas[0], lumas[1], lumas[2], lumas[3],
        );
    }
}
