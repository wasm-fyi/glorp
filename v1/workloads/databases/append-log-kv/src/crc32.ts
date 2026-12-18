// IEEE 802.3 CRC-32 (polynomial 0xEDB88320) using static lookup table

const CRC_TABLE: usize = memory.data(256 * 4);
let tableReady: bool = false;

export function initCrcTable(): void {
  if (tableReady) return;
  for (let i: u32 = 0; i < 256; i++) {
    let c: u32 = i;
    for (let k: i32 = 0; k < 8; k++) {
      if ((c & 1) != 0) {
        c = 0xedb88320 ^ (c >> 1);
      } else {
        c = c >> 1;
      }
    }
    store<u32>(CRC_TABLE + (<usize>i) * 4, c);
  }
  tableReady = true;
}

export function crc32Update(crc: u32, ptr: usize, len: u32): u32 {
  let c = crc ^ 0xffffffff;
  for (let i: u32 = 0; i < len; i++) {
    const b = load<u8>(ptr + <usize>i);
    const idx = (c ^ <u32>b) & 0xff;
    c = (c >> 8) ^ load<u32>(CRC_TABLE + (<usize>idx) * 4);
  }
  return c ^ 0xffffffff;
}

export function fnv1a32(ptr: usize, len: u32): u32 {
  let h: u32 = 0x811c9dc5;
  for (let i: u32 = 0; i < len; i++) {
    h ^= <u32>load<u8>(ptr + <usize>i);
    h *= 0x01000193;
  }
  return h;
}
