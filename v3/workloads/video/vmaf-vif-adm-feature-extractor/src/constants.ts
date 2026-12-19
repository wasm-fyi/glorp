export const WIDTH: i32 = 128;
export const HEIGHT: i32 = 96;
export const PIXELS: i32 = WIDTH * HEIGHT; // 12,288

// 4-scale dimensions
export const SCALE_W: StaticArray<i32> = [128, 64, 32, 16];
export const SCALE_H: StaticArray<i32> = [96, 48, 24, 12];
export const SCALE_BYTE_OFF: StaticArray<i32> = [
  0,
  128 * 96 * 4,
  (128 * 96 + 64 * 48) * 4,
  (128 * 96 + 64 * 48 + 32 * 24) * 4,
];

// Static linear-memory scratch planes (f32)
export const REF_U8_PTR: usize = memory.data(PIXELS);
export const PREV_U8_PTR: usize = memory.data(PIXELS);
export const DIS_U8_PTR: usize = memory.data(PIXELS);

export const PLANE_A_PTR: usize = memory.data(PIXELS * 4);
export const PLANE_B_PTR: usize = memory.data(PIXELS * 4);
export const PLANE_TMP_PTR: usize = memory.data(PIXELS * 4);

export const MU1_PTR: usize = memory.data(PIXELS * 4);
export const MU2_PTR: usize = memory.data(PIXELS * 4);
export const SIG1_PTR: usize = memory.data(PIXELS * 4);
export const SIG2_PTR: usize = memory.data(PIXELS * 4);
export const SIG12_PTR: usize = memory.data(PIXELS * 4);

// ADM wavelet subband buffers (max quarter size = 64*48 = 3072 f32 each)
export const SUB_LL_R: usize = memory.data(3072 * 4);
export const SUB_LH_R: usize = memory.data(3072 * 4);
export const SUB_HL_R: usize = memory.data(3072 * 4);
export const SUB_HH_R: usize = memory.data(3072 * 4);

export const SUB_LL_D: usize = memory.data(3072 * 4);
export const SUB_LH_D: usize = memory.data(3072 * 4);
export const SUB_HL_D: usize = memory.data(3072 * 4);
export const SUB_HH_D: usize = memory.data(3072 * 4);

// 5-tap separable Gaussian kernel [0.0625, 0.25, 0.375, 0.25, 0.0625]
export const GAUSS5_W0: f32 = 0.0625;
export const GAUSS5_W1: f32 = 0.25;
export const GAUSS5_W2: f32 = 0.375;

// ADM Contrast Sensitivity Function (CSF) weights across 4 scales x 3 oriented subbands (LH, HL, HH)
export const CSF_WEIGHTS: StaticArray<f32> = [
  0.42, 0.42, 0.28, // Scale 0 (finest frequency)
  0.86, 0.86, 0.62, // Scale 1 (peak human CSF sensitivity)
  1.00, 1.00, 0.78, // Scale 2
  0.74, 0.74, 0.56, // Scale 3 (coarsest)
];
