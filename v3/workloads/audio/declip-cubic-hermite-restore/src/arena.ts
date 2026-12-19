export const TRACK_LEN: i32 = 16384;
export const MAX_RUNS: i32 = 1024;
export const CLIP_THRESH: f32 = 0.72;
export const DETECT_THRESH: f32 = 0.7185;

// Static audio track & clipped-run metadata buffers (100% idempotent, zero GC/heap)
export const CLEAN_PTR: usize = memory.data(16384 * 4);
export const CLIPPED_PTR: usize = memory.data(16384 * 4);
export const RESTORED_PTR: usize = memory.data(16384 * 4);

export const RUN_START_PTR: usize = memory.data(1024 * 4);
export const RUN_END_PTR: usize = memory.data(1024 * 4);
export const RUN_SIGN_PTR: usize = memory.data(1024 * 4);
export const RUN_M0_PTR: usize = memory.data(1024 * 4);
export const RUN_M1_PTR: usize = memory.data(1024 * 4);
