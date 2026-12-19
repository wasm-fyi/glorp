import { ParsedNpyHeader, writeNpyHeader, parseNpyHeader } from "./npy_header";

// IEEE 802.3 CRC-32 (reflected poly 0xEDB88320)
export function crc32(ptr: usize, len: i32): u32 {
  let crc: u32 = 0xFFFFFFFF;
  for (let i = 0; i < len; i++) {
    crc ^= <u32>load<u8>(ptr + <usize>i);
    for (let b = 0; b < 8; b++) {
      const mask = <u32>(0 - <i32>(crc & 1));
      crc = (crc >> 1) ^ (0xEDB88320 & mask);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

@inline
export function writeSwapBytes(dst: usize, src: usize, elemBytes: i32, swap: bool): void {
  if (!swap || elemBytes <= 1) {
    memory.copy(dst, src, <usize>elemBytes);
    return;
  }
  if (elemBytes == 2) {
    store<u16>(dst, bswap<u16>(load<u16>(src)));
  } else if (elemBytes == 4) {
    store<u32>(dst, bswap<u32>(load<u32>(src)));
  } else if (elemBytes == 8) {
    store<u64>(dst, bswap<u64>(load<u64>(src)));
  } else {
    for (let i = 0; i < elemBytes; i++) {
      store<u8>(dst + <usize>i, load<u8>(src + <usize>(elemBytes - 1 - i)));
    }
  }
}

// Compute flat element index in C-order or F-order for up to 4D coordinates
@inline
function flatOffsetIndex(
  coords: StaticArray<i32>,
  shape: StaticArray<i32>,
  ndim: i32,
  fortranOrder: bool
): i32 {
  let idx: i32 = 0;
  let stride: i32 = 1;
  if (!fortranOrder) {
    for (let d = ndim - 1; d >= 0; d--) {
      idx += unchecked(coords[d]) * stride;
      stride *= unchecked(shape[d]);
    }
  } else {
    for (let d = 0; d < ndim; d++) {
      idx += unchecked(coords[d]) * stride;
      stride *= unchecked(shape[d]);
    }
  }
  return idx;
}

// Serialize C-order little-endian record buffer into .npy (C or F order, with endian conversion)
export function encodeNpyArray(
  dst: usize,
  dstCap: i32,
  major: u8,
  spec: ParsedNpyHeader,
  srcCOrderLE: usize
): i32 {
  const dataOff = writeNpyHeader(dst, dstCap, major, spec);
  if (dataOff < 0) return -1;

  const totalBytes = spec.totalElems * spec.recordBytes;
  if (dataOff + totalBytes > dstCap) return -1;

  const dstData = dst + <usize>dataOff;

  // Fast path: C-order and all fields little-endian -> bulk-memory copy!
  let anyBigEndian = false;
  for (let f = 0; f < spec.fieldCount; f++) {
    if (unchecked(spec.fieldBigEndian[f])) {
      anyBigEndian = true;
      break;
    }
  }
  if ((!spec.fortranOrder || spec.ndim <= 1) && !anyBigEndian) {
    memory.copy(dstData, srcCOrderLE, <usize>totalBytes);
    return dataOff + totalBytes;
  }

  // Strided C/F-order layout + per-field endianness conversion
  const coords = new StaticArray<i32>(4);
  for (let d = 0; d < 4; d++) unchecked((coords[d] = 0));

  for (let lin = 0; lin < spec.totalElems; lin++) {
    const outIdx = flatOffsetIndex(coords, spec.shape, spec.ndim, spec.fortranOrder);
    const srcRec = srcCOrderLE + <usize>(lin * spec.recordBytes);
    const dstRec = dstData + <usize>(outIdx * spec.recordBytes);

    if (!anyBigEndian) {
      memory.copy(dstRec, srcRec, <usize>spec.recordBytes);
    } else {
      for (let f = 0; f < spec.fieldCount; f++) {
        const fOff = unchecked(spec.fieldOffset[f]);
        const rep = unchecked(spec.fieldRepeat[f]);
        const eb = unchecked(spec.fieldElemBytes[f]);
        const swap = unchecked(spec.fieldBigEndian[f]);
        for (let r = 0; r < rep; r++) {
          const byteOff = <usize>(fOff + r * eb);
          writeSwapBytes(dstRec + byteOff, srcRec + byteOff, eb, swap);
        }
      }
    }

    // Increment C-order coords
    for (let d = spec.ndim - 1; d >= 0; d--) {
      const next = unchecked(coords[d]) + 1;
      if (next < unchecked(spec.shape[d])) {
        unchecked((coords[d] = next));
        break;
      }
      unchecked((coords[d] = 0));
    }
  }

  return dataOff + totalBytes;
}

// Decode .npy payload back into C-order little-endian record buffer
export function decodeNpyToCOrderLE(
  npyBuf: usize,
  npyLen: i32,
  parsed: ParsedNpyHeader,
  dstCOrderLE: usize,
  dstCap: i32
): i32 {
  if (!parseNpyHeader(npyBuf, npyLen, parsed)) return -1;
  const totalBytes = parsed.totalElems * parsed.recordBytes;
  if (parsed.dataOffset + totalBytes > npyLen || totalBytes > dstCap) return -1;

  const srcData = npyBuf + <usize>parsed.dataOffset;

  let anyBigEndian = false;
  for (let f = 0; f < parsed.fieldCount; f++) {
    if (unchecked(parsed.fieldBigEndian[f])) {
      anyBigEndian = true;
      break;
    }
  }
  if ((!parsed.fortranOrder || parsed.ndim <= 1) && !anyBigEndian) {
    memory.copy(dstCOrderLE, srcData, <usize>totalBytes);
    return totalBytes;
  }

  const coords = new StaticArray<i32>(4);
  for (let d = 0; d < 4; d++) unchecked((coords[d] = 0));

  for (let lin = 0; lin < parsed.totalElems; lin++) {
    const inIdx = flatOffsetIndex(coords, parsed.shape, parsed.ndim, parsed.fortranOrder);
    const srcRec = srcData + <usize>(inIdx * parsed.recordBytes);
    const dstRec = dstCOrderLE + <usize>(lin * parsed.recordBytes);

    if (!anyBigEndian) {
      memory.copy(dstRec, srcRec, <usize>parsed.recordBytes);
    } else {
      for (let f = 0; f < parsed.fieldCount; f++) {
        const fOff = unchecked(parsed.fieldOffset[f]);
        const rep = unchecked(parsed.fieldRepeat[f]);
        const eb = unchecked(parsed.fieldElemBytes[f]);
        const swap = unchecked(parsed.fieldBigEndian[f]);
        for (let r = 0; r < rep; r++) {
          const byteOff = <usize>(fOff + r * eb);
          writeSwapBytes(dstRec + byteOff, srcRec + byteOff, eb, swap);
        }
      }
    }

    for (let d = parsed.ndim - 1; d >= 0; d--) {
      const next = unchecked(coords[d]) + 1;
      if (next < unchecked(parsed.shape[d])) {
        unchecked((coords[d] = next));
        break;
      }
      unchecked((coords[d] = 0));
    }
  }

  return totalBytes;
}

// Minimal .npz (ZIP STORE + CRC32) writer & reader
export const MAX_NPZ_ENTRIES: i32 = 8;

export class NpzArchiveWriter {
  buf: usize = 0;
  cap: i32 = 0;
  pos: i32 = 0;
  count: i32 = 0;
  offsets: StaticArray<i32> = new StaticArray<i32>(MAX_NPZ_ENTRIES);
  sizes: StaticArray<i32> = new StaticArray<i32>(MAX_NPZ_ENTRIES);
  crcs: StaticArray<u32> = new StaticArray<u32>(MAX_NPZ_ENTRIES);
  nameLens: StaticArray<i32> = new StaticArray<i32>(MAX_NPZ_ENTRIES);
  names: StaticArray<u8> = new StaticArray<u8>(MAX_NPZ_ENTRIES * 32);

  init(buf: usize, cap: i32): void {
    this.buf = buf;
    this.cap = cap;
    this.pos = 0;
    this.count = 0;
  }

  addEntry(name: string, dataPtr: usize, dataLen: i32): bool {
    if (this.count >= MAX_NPZ_ENTRIES || name.length > 32) return false;
    const nlen = name.length;
    const hdrSize = 30 + nlen;
    if (this.pos + hdrSize + dataLen > this.cap) return false;

    const idx = this.count;
    const off = this.pos;
    const c = crc32(dataPtr, dataLen);

    unchecked((this.offsets[idx] = off));
    unchecked((this.sizes[idx] = dataLen));
    unchecked((this.crcs[idx] = c));
    unchecked((this.nameLens[idx] = nlen));

    const base = this.buf + <usize>off;
    store<u32>(base + 0, 0x04034B50); // Local file header signature
    store<u16>(base + 4, 20); // version needed
    store<u16>(base + 6, 0); // flags
    store<u16>(base + 8, 0); // compression: STORE
    store<u16>(base + 10, 0); // mod time
    store<u16>(base + 12, 0x5421); // mod date
    store<u32>(base + 14, c); // crc32
    store<u32>(base + 18, <u32>dataLen); // compressed size
    store<u32>(base + 22, <u32>dataLen); // uncompressed size
    store<u16>(base + 26, <u16>nlen); // filename len
    store<u16>(base + 28, 0); // extra len

    for (let i = 0; i < nlen; i++) {
      const ch = <u8>name.charCodeAt(i);
      store<u8>(base + <usize>(30 + i), ch);
      unchecked((this.names[idx * 32 + i] = ch));
    }

    memory.copy(base + <usize>hdrSize, dataPtr, <usize>dataLen);
    this.pos = off + hdrSize + dataLen;
    this.count++;
    return true;
  }

  finish(): i32 {
    const cdStart = this.pos;
    for (let idx = 0; idx < this.count; idx++) {
      const nlen = unchecked(this.nameLens[idx]);
      if (this.pos + 46 + nlen > this.cap) return -1;
      const base = this.buf + <usize>this.pos;
      const sz = <u32>unchecked(this.sizes[idx]);
      store<u32>(base + 0, 0x02014B50); // Central directory signature
      store<u16>(base + 4, 20); // version made by
      store<u16>(base + 6, 20); // version needed
      store<u16>(base + 8, 0);
      store<u16>(base + 10, 0); // STORE
      store<u16>(base + 12, 0);
      store<u16>(base + 14, 0x5421);
      store<u32>(base + 16, unchecked(this.crcs[idx]));
      store<u32>(base + 20, sz);
      store<u32>(base + 24, sz);
      store<u16>(base + 28, <u16>nlen);
      store<u16>(base + 30, 0);
      store<u16>(base + 32, 0);
      store<u16>(base + 34, 0);
      store<u16>(base + 36, 0);
      store<u32>(base + 38, 0);
      store<u32>(base + 42, <u32>unchecked(this.offsets[idx]));
      for (let i = 0; i < nlen; i++) {
        store<u8>(base + <usize>(46 + i), unchecked(this.names[idx * 32 + i]));
      }
      this.pos += 46 + nlen;
    }

    const cdSize = this.pos - cdStart;
    if (this.pos + 22 > this.cap) return -1;
    const eocd = this.buf + <usize>this.pos;
    store<u32>(eocd + 0, 0x06054B50); // EOCD signature
    store<u16>(eocd + 4, 0);
    store<u16>(eocd + 6, 0);
    store<u16>(eocd + 8, <u16>this.count);
    store<u16>(eocd + 10, <u16>this.count);
    store<u32>(eocd + 12, <u32>cdSize);
    store<u32>(eocd + 16, <u32>cdStart);
    store<u16>(eocd + 20, 0);
    this.pos += 22;
    return this.pos;
  }
}

export class NpzEntryView {
  dataPtr: usize = 0;
  dataLen: i32 = 0;
  crc: u32 = 0;
  valid: bool = false;
}

export function readNpzEntry(
  npzBuf: usize,
  npzLen: i32,
  entryIndex: i32,
  out: NpzEntryView
): bool {
  out.valid = false;
  if (npzLen < 22) return false;

  // Locate EOCD at end (no zip comment)
  const eocdOff = npzLen - 22;
  if (load<u32>(npzBuf + <usize>eocdOff) != 0x06054B50) return false;
  const totalEntries = <i32>load<u16>(npzBuf + <usize>(eocdOff + 10));
  const cdSize = <i32>load<u32>(npzBuf + <usize>(eocdOff + 12));
  const cdStart = <i32>load<u32>(npzBuf + <usize>(eocdOff + 16));
  if (entryIndex < 0 || entryIndex >= totalEntries) return false;
  if (cdStart + cdSize > eocdOff) return false;

  let cur = cdStart;
  for (let i = 0; i <= entryIndex; i++) {
    if (cur + 46 > cdStart + cdSize) return false;
    if (load<u32>(npzBuf + <usize>cur) != 0x02014B50) return false;
    const expectedCrc = load<u32>(npzBuf + <usize>(cur + 16));
    const compSize = <i32>load<u32>(npzBuf + <usize>(cur + 20));
    const nlen = <i32>load<u16>(npzBuf + <usize>(cur + 28));
    const extraLen = <i32>load<u16>(npzBuf + <usize>(cur + 30));
    const commentLen = <i32>load<u16>(npzBuf + <usize>(cur + 32));
    const localOff = <i32>load<u32>(npzBuf + <usize>(cur + 42));

    if (i == entryIndex) {
      if (localOff + 30 > cdStart) return false;
      if (load<u32>(npzBuf + <usize>localOff) != 0x04034B50) return false;
      const lNlen = <i32>load<u16>(npzBuf + <usize>(localOff + 26));
      const lExtra = <i32>load<u16>(npzBuf + <usize>(localOff + 28));
      const payloadOff = localOff + 30 + lNlen + lExtra;
      if (payloadOff + compSize > cdStart) return false;
      const actualCrc = crc32(npzBuf + <usize>payloadOff, compSize);
      if (actualCrc != expectedCrc) return false;
      out.dataPtr = npzBuf + <usize>payloadOff;
      out.dataLen = compSize;
      out.crc = actualCrc;
      out.valid = true;
      return true;
    }
    cur += 46 + nlen + extraLen + commentLen;
  }
  return false;
}
