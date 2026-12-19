// QMX Selector Mode Definitions (vertical 4-lane 128-bit SIMD word packing)
// Mode 0..10: (count_per_128b_word, bit_width_per_lane, ints_per_lane)

export const QMX_MODES: i32 = 11;

export const MODE_BITS = memory.data(16); // u8 bit width
export const MODE_ROWS = memory.data(16); // u8 x4-vectors per 128-bit word
export const MODE_INTS = memory.data(16); // u8 total ints per 128-bit word (4 * rows)
export const MODE_MASK = memory.data(16 * 4); // u32 mask ((1 << bits) - 1)

// Swizzle shuffle tables for 8-bit and 16-bit fast relaxed_swizzle lane expansion
export const SWZ_8BIT_ROW0 = memory.data(16);
export const SWZ_8BIT_ROW1 = memory.data(16);
export const SWZ_8BIT_ROW2 = memory.data(16);
export const SWZ_8BIT_ROW3 = memory.data(16);

export function initQmxTables(): void {
  // Selector 0: 128 x 1-bit (32 rows of 4)
  // Selector 1:  64 x 2-bit (16 rows of 4)
  // Selector 2:  40 x 3-bit (10 rows of 4)
  // Selector 3:  32 x 4-bit ( 8 rows of 4)
  // Selector 4:  24 x 5-bit ( 6 rows of 4)
  // Selector 5:  20 x 6-bit ( 5 rows of 4)
  // Selector 6:  16 x 8-bit ( 4 rows of 4)  -> relaxed_swizzle fast path!
  // Selector 7:  12 x 10-bit (3 rows of 4)
  // Selector 8:   8 x 16-bit (2 rows of 4)
  // Selector 9:   4 x 32-bit (1 row  of 4)
  // Selector 10: 16 x 0-bit run of delta=1 (0 payload words!)
  const bitsArr: i32[] = [1, 2, 3, 4, 5, 6, 8, 10, 16, 32, 0];
  const rowsArr: i32[] = [32, 16, 10, 8, 6, 5, 4, 3, 2, 1, 4];

  for (let m: i32 = 0; m < QMX_MODES; m++) {
    const b = bitsArr[m];
    const r = rowsArr[m];
    store<u8>(MODE_BITS + <usize>m, <u8>b);
    store<u8>(MODE_ROWS + <usize>m, <u8>r);
    store<u8>(MODE_INTS + <usize>m, <u8>(r * 4));
    const mask: u32 = b == 32 ? 0xffffffff : b == 0 ? 0 : (<u32>1 << b) - 1;
    store<u32>(MODE_MASK + <usize>m * 4, mask);
  }

  // Zero-extending relaxed_swizzle patterns: indices 0..15 select bytes;
  // for 8-bit vertical striped layout, row r occupies byte offset r in each 32-bit lane:
  // lane 0 byte r, lane 1 byte 4+r, lane 2 byte 8+r, lane 3 byte 12+r.
  // Since relaxed_swizzle masks or reads 0..15, we extract the 4 bytes into lanes 0,4,8,12
  // and mask off upper bytes via v128.and!
  const swzPtrs: usize[] = [
    SWZ_8BIT_ROW0,
    SWZ_8BIT_ROW1,
    SWZ_8BIT_ROW2,
    SWZ_8BIT_ROW3,
  ];
  for (let r: i32 = 0; r < 4; r++) {
    const p = swzPtrs[r];
    for (let lane: i32 = 0; lane < 4; lane++) {
      const byteIdx = <u8>(lane * 4 + r);
      store<u8>(p + <usize>(lane * 4 + 0), byteIdx);
      store<u8>(p + <usize>(lane * 4 + 1), byteIdx);
      store<u8>(p + <usize>(lane * 4 + 2), byteIdx);
      store<u8>(p + <usize>(lane * 4 + 3), byteIdx);
    }
  }
}
