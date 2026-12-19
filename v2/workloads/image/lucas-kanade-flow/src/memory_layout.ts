export const BASE_W: i32 = 128;
export const BASE_H: i32 = 128;
export const BASE_N: i32 = BASE_W * BASE_H; // 16384
export const PYR_LEVELS: i32 = 4;
// 128*128 + 64*64 + 32*32 + 16*16 = 21840 floats
export const PYR_TOTAL_FLOATS: i32 = 16384 + 4096 + 1024 + 256;
export const MAX_KEYPOINTS: i32 = 96;

export const LVL_W: StaticArray<i32> = [128, 64, 32, 16];
export const LVL_H: StaticArray<i32> = [128, 64, 32, 16];
export const LVL_OFF: StaticArray<i32> = [0, 16384, 20480, 21504];

// Static 16-byte aligned buffers (zero runtime allocation, 100% idempotent)
export const pyrA_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const pyrB_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const gradAx_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const gradAy_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const gradBx_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const gradBy_ptr: usize = memory.data(PYR_TOTAL_FLOATS * 4);
export const scratch_ptr: usize = memory.data(BASE_N * 4);
export const cornerScore_ptr: usize = memory.data(BASE_N * 4);

// Keypoints: px, py, u, v, score, valid (i32)
export const kpX_ptr: usize = memory.data(MAX_KEYPOINTS * 4);
export const kpY_ptr: usize = memory.data(MAX_KEYPOINTS * 4);
export const kpU_ptr: usize = memory.data(MAX_KEYPOINTS * 4);
export const kpV_ptr: usize = memory.data(MAX_KEYPOINTS * 4);
export const kpScore_ptr: usize = memory.data(MAX_KEYPOINTS * 4);
export const kpValid_ptr: usize = memory.data(MAX_KEYPOINTS * 4);

// Per-track temporary 7x7 template patch (49 floats padded to 52 for SIMD128)
export const tplI_ptr: usize = memory.data(52 * 4);
export const tplIx_ptr: usize = memory.data(52 * 4);
export const tplIy_ptr: usize = memory.data(52 * 4);

@inline
export function loadF32(base: usize, idx: i32): f32 {
  return load<f32>(base + <usize>(idx << 2));
}

@inline
export function storeF32(base: usize, idx: i32, val: f32): void {
  store<f32>(base + <usize>(idx << 2), val);
}

@inline
export function loadI32(base: usize, idx: i32): i32 {
  return load<i32>(base + <usize>(idx << 2));
}

@inline
export function storeI32(base: usize, idx: i32, val: i32): void {
  store<i32>(base + <usize>(idx << 2), val);
}
