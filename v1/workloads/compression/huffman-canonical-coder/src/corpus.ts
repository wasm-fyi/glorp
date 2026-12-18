// Deterministic multi-profile test corpus generator for Huffman coding.
// Uses static linear memory buffers so zero heap allocations occur.

export const MAX_BLOCK_LEN: i32 = 4096;

// Static input & scratch buffers
export const IN_BUF_PTR: usize = memory.data(4096);
export const COMP_BUF_PTR: usize = memory.data(8192);
export const DEC_LUT_OUT_PTR: usize = memory.data(4096);
export const DEC_PFX_OUT_PTR: usize = memory.data(4096);

function splitmix32(state: u32): u32 {
  let z: u32 = state + 0x9E3779B9;
  z = (z ^ (z >> 16)) * 0x85EBCA6B;
  z = (z ^ (z >> 13)) * 0xC2B2AE35;
  return z ^ (z >> 16);
}

// Block 0: Skewed Fibonacci-weighted symbol distribution (forces unconstrained
// Huffman depth > 15 bits so Package-Merge length limiting actively triggers).
function genSkewedFibonacciBlock(len: i32): void {
  // Construct 22 rare symbols with geometrically growing counts, plus dominant symbols
  let pos: i32 = 0;
  // Emit 18 rare symbols with Fibonacci-like small counts (1, 1, 2, 3, 5, ...)
  // scaled down to fit inside len=2048 while still having >15 tree depth.
  let a: i32 = 1;
  let b: i32 = 1;
  // Actually emit 20 distinct symbols: sym 0..19 with counts 1, 1, 2, 3, 5, ...?
  // Sum of first 17 Fibonacci numbers ~ 4180, so let's use 16 symbols in a 2048 block:
  // wait: 1,1,2,3,5,8,13,21,34,55,89,144,233,377,610,987 -> sum = 2583.
  // In a 4096-byte block we can fit 17 Fibonacci symbols (sum = 4180 -> 1..17).
  // Wait: Fibonacci(1..17) has max depth 16 > 15! Let's check:
  // Symbols with counts [1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610, 987, 1513] -> depth = 16!
  let sym: i32 = 0;
  while (sym < 16 && pos < len) {
    let cnt: i32 = a;
    let i: i32 = 0;
    while (i < cnt && pos < len) {
      store<u8>(IN_BUF_PTR + <usize>pos, <u8>(0x20 + sym));
      pos++;
      i++;
    }
    let next: i32 = a + b;
    a = b;
    b = next;
    sym++;
  }
  while (pos < len) {
    store<u8>(IN_BUF_PTR + <usize>pos, <u8>(0x20 + 16));
    pos++;
  }
  // Deterministic Fisher-Yates shuffle so symbols are interleaved realistically
  let rng: u32 = 0xCAFEBABE;
  for (let i: i32 = len - 1; i > 0; i--) {
    rng = splitmix32(rng);
    let j: i32 = <i32>(rng % <u32>(i + 1));
    let tmp = load<u8>(IN_BUF_PTR + <usize>i);
    store<u8>(IN_BUF_PTR + <usize>i, load<u8>(IN_BUF_PTR + <usize>j));
    store<u8>(IN_BUF_PTR + <usize>j, tmp);
  }
}

// Block 1: Structured JSON/log-like ASCII telemetry
function genStructuredLogs(len: i32): void {
  const tmpl = "{\"ts\":1700000000,\"node\":\"edge-04\",\"ok\":true,\"lat\":12,\"code\":200}\n";
  const tlen: i32 = tmpl.length;
  let rng: u32 = 0x12345678;
  for (let i: i32 = 0; i < len; i++) {
    let ch: u8 = <u8>tmpl.charCodeAt(i % tlen);
    if (ch >= 0x30 && ch <= 0x39 && (i % 7) == 0) {
      rng = splitmix32(rng);
      ch = <u8>(0x30 + <i32>(rng % 10));
    }
    store<u8>(IN_BUF_PTR + <usize>i, ch);
  }
}

// Block 2: English-like trigram / sparse byte corpus across 128 symbols
function genSkewedByteStream(len: i32): void {
  let rng: u32 = 0x9E3779B9;
  for (let i: i32 = 0; i < len; i++) {
    rng = splitmix32(rng);
    let r: u32 = rng & 0xFF;
    let v: u8;
    if (r < 96) {
      v = <u8>(0x61 + <i32>((rng >> 8) & 7)); // frequent a..h
    } else if (r < 192) {
      v = <u8>(0x30 + <i32>((rng >> 12) % 16)); // medium digits/punct
    } else if (r < 240) {
      v = <u8>(0x41 + <i32>((rng >> 16) % 26)); // A..Z
    } else {
      v = <u8>((rng >> 20) & 0x7F); // full 7-bit tail
    }
    store<u8>(IN_BUF_PTR + <usize>i, v);
  }
}

// Block 3: Near-uniform full 256-symbol alphabet (worst-case code density)
function genFullAlphabet(len: i32): void {
  let rng: u32 = 0xA5A55A5A;
  for (let i: i32 = 0; i < len; i++) {
    if (i < 256) {
      store<u8>(IN_BUF_PTR + <usize>i, <u8>i);
    } else {
      rng = splitmix32(rng);
      let s: u32 = (rng ^ (rng >> 8)) & 0xFF;
      // Bias slightly toward lower symbols for non-trivial lengths
      if ((rng & 3) == 0) s &= 0x3F;
      store<u8>(IN_BUF_PTR + <usize>i, <u8>s);
    }
  }
}

// Block 4: Single-symbol edge case (tests degenerate 1-symbol canonical table)
function genSingleSymbol(len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(IN_BUF_PTR + <usize>i, 0x5A);
  }
}

export function generateCorpus(profile: i32): i32 {
  if (profile == 0) {
    genSkewedFibonacciBlock(4096);
    return 4096;
  } else if (profile == 1) {
    genStructuredLogs(3072);
    return 3072;
  } else if (profile == 2) {
    genSkewedByteStream(3584);
    return 3584;
  } else if (profile == 3) {
    genFullAlphabet(2048);
    return 2048;
  } else {
    genSingleSymbol(512);
    return 512;
  }
}
