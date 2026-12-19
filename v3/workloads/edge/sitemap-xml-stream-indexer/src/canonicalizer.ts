// Zero-allocation RFC 3986 URL canonicalizer, XML entity decoder, and ISO-8601 date validator

export const FNV64_OFFSET: u64 = 14695981039346656037;
export const FNV64_PRIME: u64 = 1099511628211;

@inline
export function fnv64Byte(h: u64, b: u8): u64 {
  return (h ^ <u64>b) * FNV64_PRIME;
}

@inline
export function fnv64Bytes(h: u64, ptr: usize, len: i32): u64 {
  let acc = h;
  for (let i = 0; i < len; i++) {
    acc = (acc ^ <u64>load<u8>(ptr + <usize>i)) * FNV64_PRIME;
  }
  return acc;
}

@inline
export function fnv32Bytes(ptr: usize, len: i32): u32 {
  let acc: u32 = 2166136261;
  for (let i = 0; i < len; i++) {
    acc = (acc ^ <u32>load<u8>(ptr + <usize>i)) * 16777619;
  }
  return acc;
}

@inline
function hexVal(c: u8): i32 {
  if (c >= 0x30 && c <= 0x39) return <i32>(c - 0x30);
  if (c >= 0x41 && c <= 0x46) return <i32>(c - 0x41 + 10);
  if (c >= 0x61 && c <= 0x66) return <i32>(c - 0x61 + 10);
  return -1;
}

@inline
function isUnreserved(c: u8): bool {
  if ((c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a)) return true;
  if (c >= 0x30 && c <= 0x39) return true;
  return c == 0x2d || c == 0x2e || c == 0x5f || c == 0x7e; // - . _ ~
}

@inline
function toHexUpper(n: u8): u8 {
  return n < 10 ? <u8>(0x30 + n) : <u8>(0x41 + (n - 10));
}

@inline
function toLower(c: u8): u8 {
  return (c >= 0x41 && c <= 0x5a) ? <u8>(c + 0x20) : c;
}

@inline
function eqAscii(ptr: usize, len: i32, a: u8, b: u8, c: u8, d: u8): bool {
  if (len != 4) return false;
  return load<u8>(ptr) == a && load<u8>(ptr + 1) == b && load<u8>(ptr + 2) == c && load<u8>(ptr + 3) == d;
}

// Decode XML entities in-place from src -> dst, returning decoded byte length
export function unescapeXmlEntities(src: usize, len: i32, dst: usize, cap: i32): i32 {
  let i = 0;
  let o = 0;
  while (i < len && o < cap) {
    const ch = load<u8>(src + <usize>i);
    if (ch == 0x26) { // '&'
      let semi = -1;
      const maxLook = min(len, i + 12);
      for (let j = i + 1; j < maxLook; j++) {
        if (load<u8>(src + <usize>j) == 0x3b) { // ';'
          semi = j;
          break;
        }
      }
      if (semi > i + 1) {
        const elen = semi - (i + 1);
        const ep = src + <usize>(i + 1);
        if (elen == 3 && load<u8>(ep) == 0x61 && load<u8>(ep + 1) == 0x6d && load<u8>(ep + 2) == 0x70) {
          store<u8>(dst + <usize>o, 0x26); // &amp;
          o++;
          i = semi + 1;
          continue;
        } else if (elen == 2 && load<u8>(ep) == 0x6c && load<u8>(ep + 1) == 0x74) {
          store<u8>(dst + <usize>o, 0x3c); // &lt;
          o++;
          i = semi + 1;
          continue;
        } else if (elen == 2 && load<u8>(ep) == 0x67 && load<u8>(ep + 1) == 0x74) {
          store<u8>(dst + <usize>o, 0x3e); // &gt;
          o++;
          i = semi + 1;
          continue;
        } else if (eqAscii(ep, elen, 0x71, 0x75, 0x6f, 0x74)) {
          store<u8>(dst + <usize>o, 0x22); // &quot;
          o++;
          i = semi + 1;
          continue;
        } else if (eqAscii(ep, elen, 0x61, 0x70, 0x6f, 0x73)) {
          store<u8>(dst + <usize>o, 0x27); // &apos;
          o++;
          i = semi + 1;
          continue;
        } else if (elen >= 2 && load<u8>(ep) == 0x23) {
          let val: i32 = 0;
          let valid = true;
          if (elen >= 3 && (load<u8>(ep + 1) == 0x78 || load<u8>(ep + 1) == 0x58)) {
            for (let k = 2; k < elen; k++) {
              const hv = hexVal(load<u8>(ep + <usize>k));
              if (hv < 0) { valid = false; break; }
              val = (val << 4) | hv;
            }
          } else {
            for (let k = 1; k < elen; k++) {
              const dc = load<u8>(ep + <usize>k);
              if (dc < 0x30 || dc > 0x39) { valid = false; break; }
              val = val * 10 + <i32>(dc - 0x30);
            }
          }
          if (valid && val > 0 && val < 128) {
            store<u8>(dst + <usize>o, <u8>val);
            o++;
            i = semi + 1;
            continue;
          }
        }
      }
    }
    store<u8>(dst + <usize>o, ch);
    o++;
    i++;
  }
  return o;
}

// Canonicalize HTTP/HTTPS URL into dst (cap bytes), returning canonical length or -1 if invalid
export function canonicalizeUrl(
  src: usize,
  rawLen: i32,
  dst: usize,
  tmpPath: usize,
  cap: i32
): i32 {
  // Trim leading/trailing ASCII whitespace
  let start = 0;
  let end = rawLen;
  while (start < end && load<u8>(src + <usize>start) <= 0x20) start++;
  while (end > start && load<u8>(src + <usize>(end - 1)) <= 0x20) end--;
  const len = end - start;
  if (len < 8 || len > cap) return -1;

  const base = src + <usize>start;
  // Detect scheme
  const b4 = load<u8>(base + 4);
  const isHttps = (b4 | 0x20) == 0x73;
  const schemeEnd = isHttps ? 8 : 7;
  if (len <= schemeEnd) return -1;

  // Write lowercase scheme + "://"
  let o = 0;
  store<u8>(dst + 0, 0x68);
  store<u8>(dst + 1, 0x74);
  store<u8>(dst + 2, 0x74);
  store<u8>(dst + 3, 0x70);
  if (isHttps) {
    store<u8>(dst + 4, 0x73);
    store<u8>(dst + 5, 0x3a);
    store<u8>(dst + 6, 0x2f);
    store<u8>(dst + 7, 0x2f);
    o = 8;
  } else {
    store<u8>(dst + 4, 0x3a);
    store<u8>(dst + 5, 0x2f);
    store<u8>(dst + 6, 0x2f);
    o = 7;
  }

  // Parse host[:port]
  let i = schemeEnd;
  let portStart = -1;
  while (i < len) {
    const c = load<u8>(base + <usize>i);
    if (c == 0x2f || c == 0x3f || c == 0x23) break;
    if (c == 0x3a && portStart < 0) {
      portStart = i;
      i++;
      continue;
    }
    if (portStart < 0) {
      if (o < cap) {
        store<u8>(dst + <usize>o, toLower(c));
        o++;
      }
    }
    i++;
  }
  // Keep non-default port
  if (portStart >= 0) {
    let port: i32 = 0;
    for (let p = portStart + 1; p < i; p++) {
      port = port * 10 + <i32>(load<u8>(base + <usize>p) - 0x30);
    }
    const defPort = isHttps ? 443 : 80;
    if (port != defPort && port > 0) {
      if (o < cap) { store<u8>(dst + <usize>o, 0x3a); o++; }
      for (let p = portStart + 1; p < i && o < cap; p++) {
        store<u8>(dst + <usize>o, load<u8>(base + <usize>p));
        o++;
      }
    }
  }

  // Strip fragment '#...'
  let pathEnd = len;
  for (let k = i; k < len; k++) {
    if (load<u8>(base + <usize>k) == 0x23) {
      pathEnd = k;
      break;
    }
  }

  // Find query '?'
  let queryStart = pathEnd;
  for (let k = i; k < pathEnd; k++) {
    if (load<u8>(base + <usize>k) == 0x3f) {
      queryStart = k;
      break;
    }
  }

  // Normalize percent-encoding and dot segments on path [i, queryStart) into tmpPath
  let tp = 0;
  if (i >= queryStart) {
    store<u8>(tmpPath, 0x2f);
    tp = 1;
  } else {
    let k = i;
    while (k < queryStart && tp < cap - 4) {
      const c = load<u8>(base + <usize>k);
      if (c == 0x25 && k + 2 < queryStart) {
        const h1 = hexVal(load<u8>(base + <usize>(k + 1)));
        const h2 = hexVal(load<u8>(base + <usize>(k + 2)));
        if (h1 >= 0 && h2 >= 0) {
          const decoded = <u8>((h1 << 4) | h2);
          if (isUnreserved(decoded)) {
            store<u8>(tmpPath + <usize>tp, decoded);
            tp++;
          } else {
            store<u8>(tmpPath + <usize>tp, 0x25);
            store<u8>(tmpPath + <usize>(tp + 1), toHexUpper(<u8>h1));
            store<u8>(tmpPath + <usize>(tp + 2), toHexUpper(<u8>h2));
            tp += 3;
          }
          k += 3;
          continue;
        }
      }
      store<u8>(tmpPath + <usize>tp, c);
      tp++;
      k++;
    }
  }

  // Resolve dot segments in-place inside dst[o..]
  const pathBase = o;
  let po = o;
  let s = 0;
  while (s < tp) {
    if (load<u8>(tmpPath + <usize>s) == 0x2f) s++;
    let segEnd = s;
    while (segEnd < tp && load<u8>(tmpPath + <usize>segEnd) != 0x2f) segEnd++;
    const segLen = segEnd - s;
    if (segLen == 1 && load<u8>(tmpPath + <usize>s) == 0x2e) {
      // skip "."
    } else if (segLen == 2 && load<u8>(tmpPath + <usize>s) == 0x2e && load<u8>(tmpPath + <usize>(s + 1)) == 0x2e) {
      // pop last segment
      if (po > pathBase) {
        po--;
        while (po > pathBase && load<u8>(dst + <usize>(po - 1)) != 0x2f) po--;
        if (po > pathBase && load<u8>(dst + <usize>(po - 1)) == 0x2f) po--;
      }
    } else if (segLen > 0) {
      if (po < cap) { store<u8>(dst + <usize>po, 0x2f); po++; }
      const copyLen = min(segLen, cap - po);
      if (copyLen > 0) {
        memory.copy(dst + <usize>po, tmpPath + <usize>s, <usize>copyLen);
        po += copyLen;
      }
    }
    s = segEnd;
  }
  if (po == pathBase && po < cap) {
    store<u8>(dst + <usize>po, 0x2f);
    po++;
  }
  o = po;

  // Copy query string normalizing percent-encodings
  if (queryStart < pathEnd && o < cap) {
    let k = queryStart;
    while (k < pathEnd && o < cap - 3) {
      const c = load<u8>(base + <usize>k);
      if (c == 0x25 && k + 2 < pathEnd) {
        const h1 = hexVal(load<u8>(base + <usize>(k + 1)));
        const h2 = hexVal(load<u8>(base + <usize>(k + 2)));
        if (h1 >= 0 && h2 >= 0) {
          store<u8>(dst + <usize>o, 0x25);
          store<u8>(dst + <usize>(o + 1), toHexUpper(<u8>h1));
          store<u8>(dst + <usize>(o + 2), toHexUpper(<u8>h2));
          o += 3;
          k += 3;
          continue;
        }
      }
      store<u8>(dst + <usize>o, c);
      o++;
      k++;
    }
  }
  return o;
}

// Parse YYYY-MM-DD[Thh:mm:ss...] into packed u32 day/second key, or 0 if invalid
export function parseLastmodIso(ptr: usize, len: i32): u32 {
  let s = 0;
  let e = len;
  while (s < e && load<u8>(ptr + <usize>s) <= 0x20) s++;
  while (e > s && load<u8>(ptr + <usize>(e - 1)) <= 0x20) e--;
  const n = e - s;
  if (n < 10) return 0;
  const p = ptr + <usize>s;
  if (load<u8>(p + 4) != 0x2d || load<u8>(p + 7) != 0x2d) return 0;
  let y: u32 = 0;
  let m: u32 = 0;
  let d: u32 = 0;
  for (let i = 0; i < 4; i++) {
    const c = load<u8>(p + <usize>i);
    if (c < 0x30 || c > 0x39) return 0;
    y = y * 10 + <u32>(c - 0x30);
  }
  for (let i = 5; i < 7; i++) {
    const c = load<u8>(p + <usize>i);
    if (c < 0x30 || c > 0x39) return 0;
    m = m * 10 + <u32>(c - 0x30);
  }
  for (let i = 8; i < 10; i++) {
    const c = load<u8>(p + <usize>i);
    if (c < 0x30 || c > 0x39) return 0;
    d = d * 10 + <u32>(c - 0x30);
  }
  if (y < 1990 || y > 2100 || m < 1 || m > 12 || d < 1 || d > 31) return 0;
  let hh: u32 = 0;
  let mm: u32 = 0;
  if (n >= 16 && (load<u8>(p + 10) == 0x54 || load<u8>(p + 10) == 0x74) && load<u8>(p + 13) == 0x3a) {
    hh = <u32>((load<u8>(p + 11) - 0x30) * 10 + (load<u8>(p + 12) - 0x30));
    mm = <u32>((load<u8>(p + 14) - 0x30) * 10 + (load<u8>(p + 15) - 0x30));
  }
  return ((y - 1990) << 21) | (m << 17) | (d << 12) | (hh << 6) | mm;
}
