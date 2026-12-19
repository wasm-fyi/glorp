export const WIDTH: i32 = 128;
export const HEIGHT: i32 = 96;
export const PAD: i32 = 16;
export const PADDED_W: i32 = WIDTH + PAD * 2; // 160
export const PADDED_H: i32 = HEIGHT + PAD * 2; // 128
export const MB_COLS: i32 = WIDTH / 16; // 8
export const MB_ROWS: i32 = HEIGHT / 16; // 6
export const NUM_MBS: i32 = MB_COLS * MB_ROWS; // 48
export const SEARCH_RANGE: i32 = 16; // [-16, +16] integer pel within 16px padding

// Static memory.data buffers (reset deterministically per benchmark invocation)
export const CUR_FRAME_PTR: usize = memory.data(WIDTH * HEIGHT);
export const PAD_FRAME_PTR: usize = memory.data(PADDED_W * PADDED_H);
export const MV_FIELD_PTR: usize = memory.data(NUM_MBS * 4 * 4); // (mvx, mvy, cost, sad) per MB
export const PATCH22_PTR: usize = memory.data(22 * 22);
export const HPEL_H_PTR: usize = memory.data(17 * 17);
export const HPEL_V_PTR: usize = memory.data(17 * 17);
export const HPEL_HV_PTR: usize = memory.data(17 * 17);
export const PRED16_PTR: usize = memory.data(16 * 16);
export const RESID16_PTR: usize = memory.data(16 * 16 * 2);

// 16-point Multi-Hexagon grid template (H.264 JM UMHexagonS)
export const MHEX16_DX: StaticArray<i32> = [
  -4, -4, -4, -2, 0, 2, 4, 4, 4, 4, 4, 2, 0, -2, -4, -4
];
export const MHEX16_DY: StaticArray<i32> = [
  -2, 0, 2, 4, 4, 4, 2, 0, -2, -1, 1, 3, -4, -4, -3, 1
];

// 6-point Extended Hexagon template (radius 2)
export const HEX6_DX: StaticArray<i32> = [2, 1, -1, -2, -1, 1];
export const HEX6_DY: StaticArray<i32> = [0, 2, 2, 0, -2, -2];

// 4-point Small Diamond template (radius 1)
export const DIA4_DX: StaticArray<i32> = [1, 0, -1, 0];
export const DIA4_DY: StaticArray<i32> = [0, 1, 0, -1];

// 5x5 Spiral search offsets (24 points excluding center)
export const SPIRAL5_DX: StaticArray<i32> = [
  -1, 0, 1, 1, 1, 0, -1, -1,
  -2, -1, 0, 1, 2, 2, 2, 2, 2, 1, 0, -1, -2, -2, -2, -2
];
export const SPIRAL5_DY: StaticArray<i32> = [
  -1, -1, -1, 0, 1, 1, 1, 0,
  -2, -2, -2, -2, -2, -1, 0, 1, 2, 2, 2, 2, 2, 1, 0, -1
];
