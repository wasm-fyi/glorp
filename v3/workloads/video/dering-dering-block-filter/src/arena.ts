export const FRAME_W: i32 = 64;
export const FRAME_H: i32 = 64;
export const PAD: i32 = 4;
export const STRIDE: i32 = FRAME_W + 2 * PAD; // 72
export const BUF_H: i32 = FRAME_H + 2 * PAD;  // 72
export const BLOCK_SIZE: i32 = 8;
export const BLOCKS_X: i32 = FRAME_W / BLOCK_SIZE; // 8
export const BLOCKS_Y: i32 = FRAME_H / BLOCK_SIZE; // 8

// Static memory arenas (zero dynamic GC/heap allocation -> 100% idempotent)
export const SRC_PTR: usize = memory.data(STRIDE * BUF_H * 4);       // 72*72 i32
export const CLEAN_PTR: usize = memory.data(FRAME_W * FRAME_H * 4); // 64*64 i32
export const DST_PTR: usize = memory.data(FRAME_W * FRAME_H * 4);   // 64*64 i32
export const DIR_PTR: usize = memory.data(BLOCKS_X * BLOCKS_Y * 4); // 64 i32 (best dir 0..7)
export const VAR_PTR: usize = memory.data(BLOCKS_X * BLOCKS_Y * 4); // 64 i32 (direction strength)
export const HIST8_PTR: usize = memory.data(BLOCKS_X * BLOCKS_Y * 8 * 4); // 64*8 i32 gradient costs
export const PARTIAL_PTR: usize = memory.data(8 * 16 * 4);          // 8 angles x 16 line bins
export const LINE_COUNT_PTR: usize = memory.data(8 * 16 * 4);       // 8 angles x 16 counts
