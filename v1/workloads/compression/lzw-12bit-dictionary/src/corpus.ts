var rngState: u32 = 1;

function nextRng(): u32 {
  let x = rngState;
  x ^= x << 13;
  x ^= x >>> 17;
  x ^= x << 5;
  rngState = x;
  return x;
}

function appendAscii(ptr: usize, pos: i32, cap: i32, text: string): i32 {
  const n = text.length;
  let p = pos;
  for (let i = 0; i < n && p < cap; i++) {
    store<u8>(ptr + <usize>p, <u8>text.charCodeAt(i));
    p += 1;
  }
  return p;
}

function appendDec(ptr: usize, pos: i32, cap: i32, val: u32): i32 {
  let v = val;
  let tmp: u64 = 0;
  let count: i32 = 0;
  if (v == 0) {
    if (pos < cap) {
      store<u8>(ptr + <usize>pos, 48);
      return pos + 1;
    }
    return pos;
  }
  while (v > 0 && count < 8) {
    tmp = (tmp << 8) | <u64>(48 + (v % 10));
    v /= 10;
    count += 1;
  }
  let p = pos;
  while (count > 0 && p < cap) {
    store<u8>(ptr + <usize>p, <u8>(tmp & 0xFF));
    tmp >>>= 8;
    p += 1;
    count -= 1;
  }
  return p;
}

export function generateLzwCorpus(ptr: usize, cap: i32, profile: i32): i32 {
  rngState = 0x51F7A213 * <u32>(profile + 1);
  let pos: i32 = 0;

  if (profile == 0) {
    // KwKwK stress: long runs & alternating pairs ("AAAA...", "ABABAB...", "XYZXYZ...")
    let phase: i32 = 0;
    while (pos < cap) {
      const mode = phase & 3;
      const runLen = min(40 + <i32>(nextRng() & 63), cap - pos);
      if (mode == 0) {
        const ch = <u8>(65 + (phase % 6));
        for (let k = 0; k < runLen; k++) store<u8>(ptr + <usize>(pos + k), ch);
      } else if (mode == 1) {
        for (let k = 0; k < runLen; k++) store<u8>(ptr + <usize>(pos + k), (k & 1) == 0 ? 65 : 66);
      } else if (mode == 2) {
        for (let k = 0; k < runLen; k++) store<u8>(ptr + <usize>(pos + k), <u8>(88 + (k % 3)));
      } else {
        for (let k = 0; k < runLen; k++) store<u8>(ptr + <usize>(pos + k), <u8>(32 + ((k * 7 + phase) & 31)));
      }
      pos += runLen;
      phase += 1;
    }
  } else if (profile == 1) {
    // Large structured tabular payload (>20KB) to trigger multiple 4096-entry dictionary CLEAR resets
    let row: u32 = 0;
    while (pos + 96 < cap) {
      pos = appendAscii(ptr, pos, cap, "ROW=");
      pos = appendDec(ptr, pos, cap, 10000 + row);
      pos = appendAscii(ptr, pos, cap, "|CODE=LZW12|BUCKET=");
      pos = appendDec(ptr, pos, cap, nextRng() % 16);
      pos = appendAscii(ptr, pos, cap, "|VAL=");
      pos = appendDec(ptr, pos, cap, 500 + (nextRng() % 250));
      pos = appendAscii(ptr, pos, cap, "|OK\n");
      row += 1;
    }
  } else if (profile == 2) {
    // Medium payload exercising 9 -> 10 -> 11 -> 12 bit-width transitions cleanly
    for (let i = 0; i < cap; i++) {
      const r = nextRng();
      if ((i & 7) < 5) {
        store<u8>(ptr + <usize>i, <u8>((i * 5 + (i >> 4)) & 0x3F));
      } else {
        store<u8>(ptr + <usize>i, <u8>(r & 0xFF));
      }
    }
    pos = cap;
  } else {
    // Mixed dictionary pressure + structured JSON-like keys
    let seq: u32 = 1;
    while (pos + 80 < cap) {
      pos = appendAscii(ptr, pos, cap, "{\"k\":");
      pos = appendDec(ptr, pos, cap, seq & 255);
      pos = appendAscii(ptr, pos, cap, ",\"v\":\"");
      pos = appendDec(ptr, pos, cap, nextRng() % 9999);
      pos = appendAscii(ptr, pos, cap, "\",\"tag\":\"dict4096\"}\n");
      seq += 1;
    }
  }

  return pos;
}
