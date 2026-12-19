// Canonical HTTP-header Huffman codec (256 byte symbols + EOS=256)
// Uses 5-bit common lowercase/digit codes, 6/7-bit HTTP punctuation/upper, 10-bit remaining ASCII, 13-bit high bytes, 14-bit EOS.
// Kraft sum: 10*(1/32) + 26*(1/64) + 32*(1/128) + 32*(1/1024) + 156*(1/8192) + 1*(1/16384)? Wait let's make Kraft sum exact!
// Let's check exact Kraft sum for 2^14 = 16384:
//   5-bit (weight 512): 10 symbols -> 5120
//   6-bit (weight 256): 26 symbols -> 6656 (sum = 11776)
//   7-bit (weight 128): 24 symbols -> 3072 (sum = 14848)
//   8-bit (weight 64):  16 symbols -> 1024 (sum = 15872)
//   9-bit (weight 32):   8 symbols ->  256 (sum = 16128)
//  10-bit (weight 16):   2 symbols ->   32 (sum = 16160)
//  11-bit (weight 8):    0 symbols ->    0
//  12-bit (weight 4):    0 symbols ->    0
//  13-bit (weight 2):  170 symbols? Wait: 10+26+24+16+8+2 = 86; 257 - 86 = 171 symbols!
//  Wait: 16384 - 16160 = 224 weight remaining for 171 symbols:
//  171 symbols * 1 = 171, leaving 224 - 171 = 53 extra weight -> 53 symbols of length 13 (weight 2) + 118 symbols of length 14 (weight 1)!
//  Check sum: 53*2 + 118*1 = 106 + 118 = 224!
//  Total symbols: 10 + 26 + 24 + 16 + 8 + 2 + 53 + 118 = 257!
//  Total Kraft weight: 5120 + 6656 + 3072 + 1024 + 256 + 32 + 106 + 118 = 16384 = 2^14! Exact!

const NUM_SYMS: i32 = 257;
const MAX_BITS: i32 = 14;

const HUF_LEN: usize = memory.data(NUM_SYMS);
const HUF_CODE: usize = memory.data(NUM_SYMS * 4);
const FIRST_CODE: usize = memory.data((MAX_BITS + 2) * 4);
const FIRST_SYM: usize = memory.data((MAX_BITS + 2) * 4);
const SYM_BY_ORDER: usize = memory.data(NUM_SYMS * 2);
let gHufInited: bool = false;

export function huffmanInit(): void {
  if (gHufInited) return;

  // Default all 257 symbols to 14 bits
  for (let i: i32 = 0; i < NUM_SYMS; i++) {
    store<u8>(HUF_LEN + <usize>i, 14);
  }

  // 10 symbols at 5 bits
  const s5 = [0x30, 0x31, 0x32, 0x61, 0x63, 0x65, 0x69, 0x6f, 0x73, 0x74];
  for (let i: i32 = 0; i < s5.length; i++) store<u8>(HUF_LEN + <usize>s5[i], 5);

  // 26 symbols at 6 bits
  const s6 = [
    0x20, 0x25, 0x2d, 0x2e, 0x2f, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3d,
    0x41, 0x5f, 0x62, 0x64, 0x66, 0x67, 0x68, 0x6c, 0x6d, 0x6e, 0x70, 0x72, 0x75
  ];
  for (let i: i32 = 0; i < s6.length; i++) store<u8>(HUF_LEN + <usize>s6[i], 6);

  // 24 symbols at 7 bits
  const s7 = [
    0x3a, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x4b, 0x4c,
    0x4d, 0x4e, 0x4f, 0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x76
  ];
  for (let i: i32 = 0; i < s7.length; i++) store<u8>(HUF_LEN + <usize>s7[i], 7);

  // 16 symbols at 8 bits
  const s8 = [
    0x21, 0x22, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x2b, 0x2c, 0x3b, 0x3f, 0x58,
    0x59, 0x5a, 0x77, 0x78
  ];
  for (let i: i32 = 0; i < s8.length; i++) store<u8>(HUF_LEN + <usize>s8[i], 8);

  // 8 symbols at 9 bits
  const s9 = [0x40, 0x5b, 0x5d, 0x6a, 0x6b, 0x71, 0x79, 0x7a];
  for (let i: i32 = 0; i < s9.length; i++) store<u8>(HUF_LEN + <usize>s9[i], 9);

  // 2 symbols at 10 bits
  store<u8>(HUF_LEN + 0x23, 10);
  store<u8>(HUF_LEN + 0x24, 10);

  // 53 symbols at 13 bits (selected remaining printable ASCII & low control bytes)
  let assigned13: i32 = 0;
  for (let sym: i32 = 0; sym < 256 && assigned13 < 53; sym++) {
    if (load<u8>(HUF_LEN + <usize>sym) == 14) {
      store<u8>(HUF_LEN + <usize>sym, 13);
      assigned13++;
    }
  }

  // Canonical code assignment sorted by (length, symbol)
  let counts = memory.data((MAX_BITS + 1) * 4);
  for (let b: i32 = 0; b <= MAX_BITS; b++) store<i32>(counts + <usize>(b << 2), 0);
  for (let sym: i32 = 0; sym < NUM_SYMS; sym++) {
    const l = <i32>load<u8>(HUF_LEN + <usize>sym);
    store<i32>(counts + <usize>(l << 2), load<i32>(counts + <usize>(l << 2)) + 1);
  }

  let code: u32 = 0;
  let symOff: i32 = 0;
  for (let bits: i32 = 1; bits <= MAX_BITS; bits++) {
    code <<= 1;
    store<u32>(FIRST_CODE + <usize>(bits << 2), code);
    store<i32>(FIRST_SYM + <usize>(bits << 2), symOff);
    const cnt = load<i32>(counts + <usize>(bits << 2));
    for (let sym: i32 = 0; sym < NUM_SYMS; sym++) {
      if (<i32>load<u8>(HUF_LEN + <usize>sym) == bits) {
        store<u32>(HUF_CODE + <usize>(sym << 2), code);
        store<u16>(SYM_BY_ORDER + <usize>(symOff << 1), <u16>sym);
        code++;
        symOff++;
      }
    }
  }
  store<i32>(FIRST_SYM + <usize>((MAX_BITS + 1) << 2), symOff);
  gHufInited = true;
}

export function huffmanEncodedLen(src: usize, len: i32): i32 {
  huffmanInit();
  let bits: i32 = 0;
  for (let i: i32 = 0; i < len; i++) {
    const sym = <i32>load<u8>(src + <usize>i);
    bits += <i32>load<u8>(HUF_LEN + <usize>sym);
  }
  return (bits + 7) >> 3;
}

export function huffmanEncode(src: usize, len: i32, dst: usize): i32 {
  huffmanInit();
  let acc: u64 = 0;
  let accBits: i32 = 0;
  let outPos: i32 = 0;

  for (let i: i32 = 0; i < len; i++) {
    const sym = <i32>load<u8>(src + <usize>i);
    const clen = <i32>load<u8>(HUF_LEN + <usize>sym);
    const cval = <u64>load<u32>(HUF_CODE + <usize>(sym << 2));
    acc = (acc << clen) | cval;
    accBits += clen;
    while (accBits >= 8) {
      accBits -= 8;
      store<u8>(dst + <usize>outPos, <u8>((acc >> accBits) & 0xFF));
      outPos++;
    }
  }
  if (accBits > 0) {
    // Pad with MSB of EOS (all 1-bits per RFC 7541 §5.2)
    const pad = 8 - accBits;
    const lastByte = <u8>(((acc << pad) | ((<u64>1 << pad) - 1)) & 0xFF);
    store<u8>(dst + <usize>outPos, lastByte);
    outPos++;
  }
  return outPos;
}

export function huffmanDecode(src: usize, len: i32, dst: usize, maxDst: i32): i32 {
  huffmanInit();
  let code: u32 = 0;
  let bits: i32 = 0;
  let outPos: i32 = 0;

  for (let i: i32 = 0; i < len; i++) {
    const b = <u32>load<u8>(src + <usize>i);
    for (let shift: i32 = 7; shift >= 0; shift--) {
      code = (code << 1) | ((b >> shift) & 1);
      bits++;
      const fc = load<u32>(FIRST_CODE + <usize>(bits << 2));
      const fs = load<i32>(FIRST_SYM + <usize>(bits << 2));
      const ns = load<i32>(FIRST_SYM + <usize>((bits + 1) << 2));
      const cnt = ns - fs;
      if (cnt > 0 && code >= fc && code - fc < <u32>cnt) {
        const sym = <i32>load<u16>(SYM_BY_ORDER + <usize>((fs + <i32>(code - fc)) << 1));
        if (sym == 256) return -1; // EOS symbol in stream is invalid
        if (outPos >= maxDst) return -1;
        store<u8>(dst + <usize>outPos, <u8>sym);
        outPos++;
        code = 0;
        bits = 0;
      } else if (bits >= MAX_BITS) {
        return -1;
      }
    }
  }
  // Remaining bits (< 8) must be all 1s (prefix of EOS)
  if (bits > 0) {
    const expectedPad: u32 = (<u32>1 << bits) - 1;
    if (code != expectedPad) return -1;
  }
  return outPos;
}
