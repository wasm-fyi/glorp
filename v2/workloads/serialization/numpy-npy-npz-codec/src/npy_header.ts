// NumPy .npy v1.0 / v2.0 / v3.0 header encoder & parser (no heap allocations per call)

export const MAX_DIMS: i32 = 4;
export const MAX_FIELDS: i32 = 8;
export const MAX_NAME_LEN: i32 = 16;

// Kind codes
export const KIND_U1: i32 = 1;
export const KIND_I2: i32 = 2;
export const KIND_U2: i32 = 3;
export const KIND_I4: i32 = 4;
export const KIND_U4: i32 = 5;
export const KIND_F4: i32 = 6;
export const KIND_F8: i32 = 7;
export const KIND_BYTES: i32 = 8;

export class ParsedNpyHeader {
  major: u8 = 1;
  minor: u8 = 0;
  headerLen: u32 = 0;
  dataOffset: i32 = 0;
  fortranOrder: bool = false;
  ndim: i32 = 0;
  shape: StaticArray<i32> = new StaticArray<i32>(MAX_DIMS);
  totalElems: i32 = 0;
  isStructured: bool = false;
  fieldCount: i32 = 0;
  fieldKind: StaticArray<i32> = new StaticArray<i32>(MAX_FIELDS);
  fieldBigEndian: StaticArray<bool> = new StaticArray<bool>(MAX_FIELDS);
  fieldRepeat: StaticArray<i32> = new StaticArray<i32>(MAX_FIELDS);
  fieldElemBytes: StaticArray<i32> = new StaticArray<i32>(MAX_FIELDS);
  fieldOffset: StaticArray<i32> = new StaticArray<i32>(MAX_FIELDS);
  fieldNameLen: StaticArray<i32> = new StaticArray<i32>(MAX_FIELDS);
  fieldNames: StaticArray<u8> = new StaticArray<u8>(MAX_FIELDS * MAX_NAME_LEN);
  recordBytes: i32 = 0;
  valid: bool = false;

  reset(): void {
    this.major = 1;
    this.minor = 0;
    this.headerLen = 0;
    this.dataOffset = 0;
    this.fortranOrder = false;
    this.ndim = 0;
    this.totalElems = 0;
    this.isStructured = false;
    this.fieldCount = 0;
    this.recordBytes = 0;
    this.valid = false;
    for (let i = 0; i < MAX_DIMS; i++) unchecked((this.shape[i] = 0));
    for (let i = 0; i < MAX_FIELDS; i++) {
      unchecked((this.fieldKind[i] = 0));
      unchecked((this.fieldBigEndian[i] = false));
      unchecked((this.fieldRepeat[i] = 1));
      unchecked((this.fieldElemBytes[i] = 0));
      unchecked((this.fieldOffset[i] = 0));
      unchecked((this.fieldNameLen[i] = 0));
    }
  }
}

@inline
function putByte(buf: usize, pos: i32, b: u8): i32 {
  store<u8>(buf + <usize>pos, b);
  return pos + 1;
}

function putAscii(buf: usize, pos: i32, s: string): i32 {
  const n = s.length;
  for (let i = 0; i < n; i++) {
    store<u8>(buf + <usize>(pos + i), <u8>s.charCodeAt(i));
  }
  return pos + n;
}

function putUint(buf: usize, pos: i32, val: i32): i32 {
  if (val == 0) {
    return putByte(buf, pos, 0x30);
  }
  let v = val;
  let digits: i32 = 0;
  let tmp: i32 = v;
  while (tmp > 0) {
    digits++;
    tmp /= 10;
  }
  let end = pos + digits;
  let idx = end - 1;
  while (v > 0) {
    store<u8>(buf + <usize>idx, <u8>(0x30 + (v % 10)));
    v /= 10;
    idx--;
  }
  return end;
}

function putDescr(buf: usize, pos: i32, kind: i32, bigEndian: bool, elemBytes: i32): i32 {
  if (kind == KIND_U1) {
    return putAscii(buf, pos, "|u1");
  }
  if (kind == KIND_BYTES) {
    pos = putAscii(buf, pos, "|S");
    return putUint(buf, pos, elemBytes);
  }
  pos = putByte(buf, pos, bigEndian ? 0x3E : 0x3C); // '>' or '<'
  if (kind == KIND_I2) return putAscii(buf, pos, "i2");
  if (kind == KIND_U2) return putAscii(buf, pos, "u2");
  if (kind == KIND_I4) return putAscii(buf, pos, "i4");
  if (kind == KIND_U4) return putAscii(buf, pos, "u4");
  if (kind == KIND_F4) return putAscii(buf, pos, "f4");
  return putAscii(buf, pos, "f8");
}

// Writes .npy magic + version + 64-byte aligned header into dst[0..]. Returns dataOffset.
export function writeNpyHeader(
  dst: usize,
  cap: i32,
  major: u8,
  spec: ParsedNpyHeader
): i32 {
  const prefixLen: i32 = major >= 2 ? 12 : 10;
  if (cap < 64) return -1;

  // Magic "\x93NUMPY"
  store<u8>(dst + 0, 0x93);
  store<u8>(dst + 1, 0x4E);
  store<u8>(dst + 2, 0x55);
  store<u8>(dst + 3, 0x4D);
  store<u8>(dst + 4, 0x50);
  store<u8>(dst + 5, 0x59);
  store<u8>(dst + 6, major);
  store<u8>(dst + 7, 0);

  let p = prefixLen;
  p = putAscii(dst, p, "{'descr': ");
  if (!spec.isStructured) {
    p = putByte(dst, p, 0x27); // '\''
    p = putDescr(
      dst,
      p,
      unchecked(spec.fieldKind[0]),
      unchecked(spec.fieldBigEndian[0]),
      unchecked(spec.fieldElemBytes[0])
    );
    p = putByte(dst, p, 0x27);
  } else {
    p = putByte(dst, p, 0x5B); // '['
    for (let f = 0; f < spec.fieldCount; f++) {
      if (f > 0) p = putAscii(dst, p, ", ");
      p = putAscii(dst, p, "('");
      const nlen = unchecked(spec.fieldNameLen[f]);
      for (let k = 0; k < nlen; k++) {
        const ch = unchecked(spec.fieldNames[f * MAX_NAME_LEN + k]);
        p = putByte(dst, p, ch);
      }
      p = putAscii(dst, p, "', '");
      p = putDescr(
        dst,
        p,
        unchecked(spec.fieldKind[f]),
        unchecked(spec.fieldBigEndian[f]),
        unchecked(spec.fieldElemBytes[f])
      );
      p = putByte(dst, p, 0x27);
      const rep = unchecked(spec.fieldRepeat[f]);
      if (rep > 1) {
        p = putAscii(dst, p, ", (");
        p = putUint(dst, p, rep);
        p = putAscii(dst, p, ",)");
      }
      p = putByte(dst, p, 0x29); // ')'
    }
    p = putByte(dst, p, 0x5D); // ']'
  }

  p = putAscii(dst, p, ", 'fortran_order': ");
  p = putAscii(dst, p, spec.fortranOrder ? "True" : "False");
  p = putAscii(dst, p, ", 'shape': (");
  for (let d = 0; d < spec.ndim; d++) {
    if (d > 0) p = putAscii(dst, p, ", ");
    p = putUint(dst, p, unchecked(spec.shape[d]));
  }
  if (spec.ndim == 1) p = putByte(dst, p, 0x2C); // trailing comma for 1-tuple
  p = putAscii(dst, p, "), }");

  // Pad with spaces so (p + pad + 1) % 64 == 0, followed by '\n'
  const unpaddedTotal = p + 1;
  const rem = unpaddedTotal & 63;
  const pad = rem == 0 ? 0 : 64 - rem;
  if (p + pad + 1 > cap) return -1;

  if (pad > 0) {
    memory.fill(dst + <usize>p, 0x20, <usize>pad);
    p += pad;
  }
  store<u8>(dst + <usize>p, 0x0A); // '\n'
  p += 1;

  const hdrLen = p - prefixLen;
  if (major == 1) {
    store<u16>(dst + 8, <u16>hdrLen);
  } else {
    store<u32>(dst + 8, <u32>hdrLen);
  }
  return p;
}

@inline
function skipWs(buf: usize, cur: i32, end: i32): i32 {
  while (cur < end) {
    const c = load<u8>(buf + <usize>cur);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
      cur++;
    } else {
      break;
    }
  }
  return cur;
}

function matchLit(buf: usize, cur: i32, end: i32, lit: string): bool {
  const n = lit.length;
  if (cur + n > end) return false;
  for (let i = 0; i < n; i++) {
    if (load<u8>(buf + <usize>(cur + i)) != <u8>lit.charCodeAt(i)) return false;
  }
  return true;
}

function parseQuotedDescr(
  buf: usize,
  cur: i32,
  end: i32,
  out: ParsedNpyHeader,
  fieldIdx: i32
): i32 {
  cur = skipWs(buf, cur, end);
  if (cur >= end) return -1;
  const q = load<u8>(buf + <usize>cur);
  if (q != 0x27 && q != 0x22) return -1;
  cur++;
  const start = cur;
  while (cur < end && load<u8>(buf + <usize>cur) != q) cur++;
  if (cur >= end) return -1;
  const dlen = cur - start;
  if (dlen < 2) return -1;

  const endian = load<u8>(buf + <usize>start);
  const bigEndian = endian == 0x3E; // '>'
  const typeCh = load<u8>(buf + <usize>(start + 1));

  let sizeVal: i32 = 0;
  for (let i = start + 2; i < cur; i++) {
    const ch = load<u8>(buf + <usize>i);
    if (ch < 0x30 || ch > 0x39) return -1;
    sizeVal = sizeVal * 10 + <i32>(ch - 0x30);
  }

  let kind: i32 = 0;
  if (typeCh == 0x75 && sizeVal == 1) kind = KIND_U1;
  else if (typeCh == 0x69 && sizeVal == 2) kind = KIND_I2;
  else if (typeCh == 0x75 && sizeVal == 2) kind = KIND_U2;
  else if (typeCh == 0x69 && sizeVal == 4) kind = KIND_I4;
  else if (typeCh == 0x75 && sizeVal == 4) kind = KIND_U4;
  else if (typeCh == 0x66 && sizeVal == 4) kind = KIND_F4;
  else if (typeCh == 0x66 && sizeVal == 8) kind = KIND_F8;
  else if (typeCh == 0x53 && sizeVal > 0) kind = KIND_BYTES;
  else return -1;

  unchecked((out.fieldKind[fieldIdx] = kind));
  unchecked((out.fieldBigEndian[fieldIdx] = bigEndian));
  unchecked((out.fieldElemBytes[fieldIdx] = sizeVal));
  return cur + 1;
}

function parseIntToken(buf: usize, cur: i32, end: i32, outIdx: StaticArray<i32>): i32 {
  cur = skipWs(buf, cur, end);
  if (cur >= end) return -1;
  let val: i32 = 0;
  let digits: i32 = 0;
  while (cur < end) {
    const c = load<u8>(buf + <usize>cur);
    if (c >= 0x30 && c <= 0x39) {
      val = val * 10 + <i32>(c - 0x30);
      digits++;
      cur++;
    } else {
      break;
    }
  }
  if (digits == 0) return -1;
  unchecked((outIdx[0] = val));
  return cur;
}

const tmpNum = new StaticArray<i32>(1);

export function parseNpyHeader(buf: usize, bufLen: i32, out: ParsedNpyHeader): bool {
  out.reset();
  if (bufLen < 16) return false;

  if (
    load<u8>(buf + 0) != 0x93 ||
    load<u8>(buf + 1) != 0x4E ||
    load<u8>(buf + 2) != 0x55 ||
    load<u8>(buf + 3) != 0x4D ||
    load<u8>(buf + 4) != 0x50 ||
    load<u8>(buf + 5) != 0x59
  ) {
    return false;
  }

  const major = load<u8>(buf + 6);
  const minor = load<u8>(buf + 7);
  if (major < 1 || major > 3 || minor != 0) return false;

  const prefixLen: i32 = major >= 2 ? 12 : 10;
  const hdrLen: i32 =
    major == 1 ? <i32>load<u16>(buf + 8) : <i32>load<u32>(buf + 8);
  if (hdrLen <= 0 || prefixLen + hdrLen > bufLen) return false;

  const dataOffset = prefixLen + hdrLen;
  if ((dataOffset & 63) != 0) return false; // Must be 64-byte aligned
  if (load<u8>(buf + <usize>(dataOffset - 1)) != 0x0A) return false;

  out.major = major;
  out.minor = minor;
  out.headerLen = <u32>hdrLen;
  out.dataOffset = dataOffset;

  let cur = skipWs(buf, prefixLen, dataOffset);
  if (cur >= dataOffset || load<u8>(buf + <usize>cur) != 0x7B) return false; // '{'
  cur++;

  let seenDescr = false;
  let seenFortran = false;
  let seenShape = false;

  while (cur < dataOffset) {
    cur = skipWs(buf, cur, dataOffset);
    if (cur >= dataOffset) return false;
    const ch = load<u8>(buf + <usize>cur);
    if (ch == 0x7D) {
      // '}'
      cur++;
      break;
    }
    if (ch == 0x2C) {
      cur++;
      continue;
    }
    if (ch != 0x27 && ch != 0x22) return false;
    const kq = ch;
    cur++;
    const keyStart = cur;
    while (cur < dataOffset && load<u8>(buf + <usize>cur) != kq) cur++;
    if (cur >= dataOffset) return false;
    const keyLen = cur - keyStart;
    cur++; // skip closing quote

    cur = skipWs(buf, cur, dataOffset);
    if (cur >= dataOffset || load<u8>(buf + <usize>cur) != 0x3A) return false; // ':'
    cur++;
    cur = skipWs(buf, cur, dataOffset);

    if (keyLen == 5 && matchLit(buf, keyStart, dataOffset, "descr")) {
      seenDescr = true;
      if (load<u8>(buf + <usize>cur) == 0x5B) {
        // Structured dtype list [...]
        out.isStructured = true;
        cur++;
        let recOff: i32 = 0;
        while (cur < dataOffset) {
          cur = skipWs(buf, cur, dataOffset);
          if (cur >= dataOffset) return false;
          const c = load<u8>(buf + <usize>cur);
          if (c == 0x5D) {
            cur++;
            break;
          }
          if (c == 0x2C) {
            cur++;
            continue;
          }
          if (c != 0x28 || out.fieldCount >= MAX_FIELDS) return false; // '('
          cur++;
          cur = skipWs(buf, cur, dataOffset);
          const nq = load<u8>(buf + <usize>cur);
          if (nq != 0x27 && nq != 0x22) return false;
          cur++;
          const fIdx = out.fieldCount;
          let nlen: i32 = 0;
          while (cur < dataOffset && load<u8>(buf + <usize>cur) != nq) {
            if (nlen < MAX_NAME_LEN) {
              unchecked((out.fieldNames[fIdx * MAX_NAME_LEN + nlen] = load<u8>(buf + <usize>cur)));
              nlen++;
            }
            cur++;
          }
          if (cur >= dataOffset) return false;
          cur++; // closing quote
          unchecked((out.fieldNameLen[fIdx] = nlen));

          cur = skipWs(buf, cur, dataOffset);
          if (load<u8>(buf + <usize>cur) != 0x2C) return false;
          cur++;
          cur = parseQuotedDescr(buf, cur, dataOffset, out, fIdx);
          if (cur < 0) return false;

          let rep: i32 = 1;
          cur = skipWs(buf, cur, dataOffset);
          if (load<u8>(buf + <usize>cur) == 0x2C) {
            cur++;
            cur = skipWs(buf, cur, dataOffset);
            if (load<u8>(buf + <usize>cur) == 0x28) {
              cur++;
              cur = parseIntToken(buf, cur, dataOffset, tmpNum);
              if (cur < 0) return false;
              rep = unchecked(tmpNum[0]);
              while (cur < dataOffset && load<u8>(buf + <usize>cur) != 0x29) cur++;
              if (cur >= dataOffset) return false;
              cur++;
            }
          }
          cur = skipWs(buf, cur, dataOffset);
          if (load<u8>(buf + <usize>cur) != 0x29) return false;
          cur++;

          unchecked((out.fieldRepeat[fIdx] = rep));
          unchecked((out.fieldOffset[fIdx] = recOff));
          recOff += rep * unchecked(out.fieldElemBytes[fIdx]);
          out.fieldCount++;
        }
        out.recordBytes = recOff;
      } else {
        out.isStructured = false;
        out.fieldCount = 1;
        cur = parseQuotedDescr(buf, cur, dataOffset, out, 0);
        if (cur < 0) return false;
        unchecked((out.fieldRepeat[0] = 1));
        unchecked((out.fieldOffset[0] = 0));
        out.recordBytes = unchecked(out.fieldElemBytes[0]);
      }
    } else if (keyLen == 13 && matchLit(buf, keyStart, dataOffset, "fortran_order")) {
      seenFortran = true;
      if (matchLit(buf, cur, dataOffset, "True")) {
        out.fortranOrder = true;
        cur += 4;
      } else if (matchLit(buf, cur, dataOffset, "False")) {
        out.fortranOrder = false;
        cur += 5;
      } else {
        return false;
      }
    } else if (keyLen == 5 && matchLit(buf, keyStart, dataOffset, "shape")) {
      seenShape = true;
      if (load<u8>(buf + <usize>cur) != 0x28) return false;
      cur++;
      let nd: i32 = 0;
      let total: i32 = 1;
      while (cur < dataOffset) {
        cur = skipWs(buf, cur, dataOffset);
        if (cur >= dataOffset) return false;
        const c = load<u8>(buf + <usize>cur);
        if (c == 0x29) {
          cur++;
          break;
        }
        if (c == 0x2C) {
          cur++;
          continue;
        }
        if (nd >= MAX_DIMS) return false;
        cur = parseIntToken(buf, cur, dataOffset, tmpNum);
        if (cur < 0) return false;
        const dim = unchecked(tmpNum[0]);
        unchecked((out.shape[nd] = dim));
        nd++;
        total *= dim;
      }
      out.ndim = nd;
      out.totalElems = total;
    } else {
      return false;
    }
  }

  out.valid = seenDescr && seenFortran && seenShape && out.recordBytes > 0;
  return out.valid;
}
