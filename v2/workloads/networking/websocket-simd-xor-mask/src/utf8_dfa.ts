// Bjoern Hoehrmann UTF-8 DFA (MIT License) adapted to static memory.data tables
export const UTF8_ACCEPT: u32 = 0;
export const UTF8_REJECT: u32 = 12;

const UTF8D: usize = memory.data<u8>([
  // Byte -> character class (0..255)
  0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
  0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
  0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
  0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
  1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1, 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,
  7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7, 7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
  8,8,2,2,2,2,2,2,2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,
  10,3,3,3,3,3,3,3,3,3,3,3,3,4,3,3, 11,6,6,6,5,8,8,8,8,8,8,8,8,8,8,8,
  // State transition table (9 * 12 = 108 entries)
  0,12,24,36,60,96,84,12,12,12,48,72, 12,12,12,12,12,12,12,12,12,12,12,12,
  12, 0,12,12,12,12,12, 0,12, 0,12,12, 12,24,12,12,12,12,12,24,12,24,12,12,
  12,12,12,12,12,12,12,24,12,12,12,12, 12,24,12,12,12,12,12,12,12,24,12,12,
  12,12,12,12,12,12,12,36,12,36,12,12, 12,36,12,12,12,12,12,36,12,36,12,12,
  12,36,12,12,12,12,12,12,12,12,12,12,
]);

@inline
export function utf8Step(state: u32, byteVal: u8): u32 {
  const type = <u32>load<u8>(UTF8D + <usize>byteVal);
  return <u32>load<u8>(UTF8D + 256 + <usize>(state + type));
}

export function utf8ScanSimd(ptr: usize, len: i32, initialState: u32): u32 {
  let state = initialState;
  let i: i32 = 0;
  while (i + 16 <= len) {
    if (state == UTF8_ACCEPT) {
      const vec = v128.load(ptr + <usize>i);
      if (i8x16.bitmask(vec) == 0) {
        i += 16;
        continue;
      }
    }
    const endChunk = i + 16;
    while (i < endChunk) {
      state = utf8Step(state, load<u8>(ptr + <usize>i));
      if (state == UTF8_REJECT) return UTF8_REJECT;
      i++;
    }
  }
  while (i < len) {
    state = utf8Step(state, load<u8>(ptr + <usize>i));
    if (state == UTF8_REJECT) return UTF8_REJECT;
    i++;
  }
  return state;
}
