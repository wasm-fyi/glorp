import "./abort";
import {
  ParsedNpyHeader,
  KIND_F8,
  KIND_F4,
  KIND_I4,
  KIND_U4,
  KIND_BYTES,
  MAX_NAME_LEN,
  writeNpyHeader,
  parseNpyHeader,
} from "./npy_header";
import {
  encodeNpyArray,
  decodeNpyToCOrderLE,
  NpzArchiveWriter,
  NpzEntryView,
  readNpzEntry,
} from "./npy_codec";

const BUF_CAP: i32 = 65536;
const NPZ_CAP: i32 = 131072;

const rawSrc = new StaticArray<u8>(BUF_CAP);
const npyBuf = new StaticArray<u8>(BUF_CAP);
const decodedBuf = new StaticArray<u8>(BUF_CAP);
const npzBuf = new StaticArray<u8>(NPZ_CAP);

const gSpec = new ParsedNpyHeader();
const gParsed = new ParsedNpyHeader();
const gNpzWriter = new NpzArchiveWriter();
const gNpzView = new NpzEntryView();

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function setFieldName(spec: ParsedNpyHeader, fIdx: i32, name: string): void {
  const n = name.length < MAX_NAME_LEN ? name.length : MAX_NAME_LEN;
  unchecked((spec.fieldNameLen[fIdx] = n));
  for (let i = 0; i < n; i++) {
    unchecked((spec.fieldNames[fIdx * MAX_NAME_LEN + i] = <u8>name.charCodeAt(i)));
  }
}

function runKAT(): u64 {
  const scratchPtr = changetype<usize>(npyBuf);
  const spec = gSpec;
  const parsed = gParsed;

  // KAT 1: v1.0 1D <f8 (17,) 64-byte header alignment check
  spec.reset();
  spec.ndim = 1;
  unchecked((spec.shape[0] = 17));
  spec.totalElems = 17;
  spec.fortranOrder = false;
  spec.fieldCount = 1;
  unchecked((spec.fieldKind[0] = KIND_F8));
  unchecked((spec.fieldBigEndian[0] = false));
  unchecked((spec.fieldRepeat[0] = 1));
  unchecked((spec.fieldElemBytes[0] = 8));
  spec.recordBytes = 8;

  const off1 = writeNpyHeader(scratchPtr, BUF_CAP, 1, spec);
  if (off1 <= 0 || (off1 & 63) != 0) return 0xDEAD0101;
  if (!parseNpyHeader(scratchPtr, off1, parsed)) return 0xDEAD0102;
  if (parsed.major != 1 || parsed.ndim != 1 || unchecked(parsed.shape[0]) != 17) {
    return 0xDEAD0103;
  }

  // KAT 2: Reject unaligned header
  store<u8>(scratchPtr + 8, <u8>(load<u8>(scratchPtr + 8) - 1));
  if (parseNpyHeader(scratchPtr, off1, parsed)) return 0xDEAD0104;

  return 0;
}

export function benchmark(): u64 {
  const katErr = runKAT();
  if (katErr != 0) return katErr;

  const rawPtr = changetype<usize>(rawSrc);
  const npyPtr = changetype<usize>(npyBuf);
  const decPtr = changetype<usize>(decodedBuf);
  const archivePtr = changetype<usize>(npzBuf);

  gNpzWriter.init(archivePtr, NPZ_CAP);
  let h: u64 = 14695981039346656037;

  // Array 1: 2D Fortran-order <f8 matrix (24, 32) in .npy v1.0
  {
    const rows: i32 = 24;
    const cols: i32 = 32;
    const count = rows * cols;
    for (let i = 0; i < count; i++) {
      const val: f64 = <f64>(i - 300) * 0.125 + <f64>(i % 7) * 0.0625;
      store<f64>(rawPtr + <usize>(i * 8), val);
    }

    gSpec.reset();
    gSpec.ndim = 2;
    unchecked((gSpec.shape[0] = rows));
    unchecked((gSpec.shape[1] = cols));
    gSpec.totalElems = count;
    gSpec.fortranOrder = true;
    gSpec.fieldCount = 1;
    unchecked((gSpec.fieldKind[0] = KIND_F8));
    unchecked((gSpec.fieldBigEndian[0] = false));
    unchecked((gSpec.fieldRepeat[0] = 1));
    unchecked((gSpec.fieldElemBytes[0] = 8));
    gSpec.recordBytes = 8;

    const npyLen = encodeNpyArray(npyPtr, BUF_CAP, 1, gSpec, rawPtr);
    if (npyLen <= 0) return 0xDEAD0201;
    if (!gNpzWriter.addEntry("weights_f.npy", npyPtr, npyLen)) return 0xDEAD0202;

    const decBytes = decodeNpyToCOrderLE(npyPtr, npyLen, gParsed, decPtr, BUF_CAP);
    if (decBytes != count * 8) return 0xDEAD0203;
    for (let i = 0; i < count; i++) {
      const a = load<u64>(rawPtr + <usize>(i * 8));
      const b = load<u64>(decPtr + <usize>(i * 8));
      if (a != b) return 0xDEAD0204;
      h = fnv1a64(h, b);
    }
    h = fnv1a64(h, <u64>gParsed.dataOffset);
  }

  // Array 2: 3D big-endian >i4 tensor (8, 12, 10) in C-order (.npy v2.0)
  {
    const count = 8 * 12 * 10;
    for (let i = 0; i < count; i++) {
      const v: i32 = (i * 2654435761) ^ (i << 7);
      store<i32>(rawPtr + <usize>(i * 4), v);
    }

    gSpec.reset();
    gSpec.ndim = 3;
    unchecked((gSpec.shape[0] = 8));
    unchecked((gSpec.shape[1] = 12));
    unchecked((gSpec.shape[2] = 10));
    gSpec.totalElems = count;
    gSpec.fortranOrder = false;
    gSpec.fieldCount = 1;
    unchecked((gSpec.fieldKind[0] = KIND_I4));
    unchecked((gSpec.fieldBigEndian[0] = true));
    unchecked((gSpec.fieldRepeat[0] = 1));
    unchecked((gSpec.fieldElemBytes[0] = 4));
    gSpec.recordBytes = 4;

    const npyLen = encodeNpyArray(npyPtr, BUF_CAP, 2, gSpec, rawPtr);
    if (npyLen <= 0) return 0xDEAD0301;
    if (!gNpzWriter.addEntry("indices_be.npy", npyPtr, npyLen)) return 0xDEAD0302;

    const decBytes = decodeNpyToCOrderLE(npyPtr, npyLen, gParsed, decPtr, BUF_CAP);
    if (decBytes != count * 4) return 0xDEAD0303;
    for (let i = 0; i < count; i++) {
      const a = load<u32>(rawPtr + <usize>(i * 4));
      const b = load<u32>(decPtr + <usize>(i * 4));
      if (a != b) return 0xDEAD0304;
      h = fnv1a64(h, <u64>b);
    }
    h = fnv1a64(h, <u64>gParsed.dataOffset);
  }

  // Array 3: Structured dtype v3.0 Fortran-order [('id', '<u4'), ('pos', '>f4', (3,)), ('tag', '|S8')]
  // shape = (16, 8) = 128 records, 24 bytes per record
  {
    const count = 16 * 8;
    const recBytes = 4 + 12 + 8; // 24 bytes
    for (let i = 0; i < count; i++) {
      const rec = rawPtr + <usize>(i * recBytes);
      store<u32>(rec + 0, <u32>(10000 + i * 13));
      store<f32>(rec + 4, <f32>i * 0.5);
      store<f32>(rec + 8, <f32>(i & 15) * -1.25);
      store<f32>(rec + 12, <f32>(i >> 4) + 3.5);
      for (let k = 0; k < 8; k++) {
        store<u8>(rec + <usize>(16 + k), <u8>(0x41 + ((i + k) % 26)));
      }
    }

    gSpec.reset();
    gSpec.ndim = 2;
    unchecked((gSpec.shape[0] = 16));
    unchecked((gSpec.shape[1] = 8));
    gSpec.totalElems = count;
    gSpec.fortranOrder = true;
    gSpec.isStructured = true;
    gSpec.fieldCount = 3;

    setFieldName(gSpec, 0, "id");
    unchecked((gSpec.fieldKind[0] = KIND_U4));
    unchecked((gSpec.fieldBigEndian[0] = false));
    unchecked((gSpec.fieldRepeat[0] = 1));
    unchecked((gSpec.fieldElemBytes[0] = 4));
    unchecked((gSpec.fieldOffset[0] = 0));

    setFieldName(gSpec, 1, "pos");
    unchecked((gSpec.fieldKind[1] = KIND_F4));
    unchecked((gSpec.fieldBigEndian[1] = true));
    unchecked((gSpec.fieldRepeat[1] = 3));
    unchecked((gSpec.fieldElemBytes[1] = 4));
    unchecked((gSpec.fieldOffset[1] = 4));

    setFieldName(gSpec, 2, "tag");
    unchecked((gSpec.fieldKind[2] = KIND_BYTES));
    unchecked((gSpec.fieldBigEndian[2] = false));
    unchecked((gSpec.fieldRepeat[2] = 1));
    unchecked((gSpec.fieldElemBytes[2] = 8));
    unchecked((gSpec.fieldOffset[2] = 16));
    gSpec.recordBytes = recBytes;

    const npyLen = encodeNpyArray(npyPtr, BUF_CAP, 3, gSpec, rawPtr);
    if (npyLen <= 0) return 0xDEAD0401;
    if (!gNpzWriter.addEntry("records.npy", npyPtr, npyLen)) return 0xDEAD0402;
  }

  const npzLen = gNpzWriter.finish();
  if (npzLen <= 0) return 0xDEAD0501;

  // Read back all 3 entries from .npz archive, verify CRC-32 and decode .npy payloads
  for (let e = 0; e < 3; e++) {
    if (!readNpzEntry(archivePtr, npzLen, e, gNpzView)) return 0xDEAD0502;
    const decBytes = decodeNpyToCOrderLE(
      gNpzView.dataPtr,
      gNpzView.dataLen,
      gParsed,
      decPtr,
      BUF_CAP
    );
    if (decBytes <= 0 || !gParsed.valid) return 0xDEAD0503;
    h = fnv1a64(h, <u64>gNpzView.crc);
    h = fnv1a64(h, <u64>decBytes);
    for (let i = 0; i < decBytes; i += 8) {
      if (i + 8 <= decBytes) {
        h = fnv1a64(h, load<u64>(decPtr + <usize>i));
      }
    }
  }

  // Verify CRC tamper rejection in .npz
  const savedByte = load<u8>(archivePtr + 64);
  store<u8>(archivePtr + 64, savedByte ^ 0x5A);
  if (readNpzEntry(archivePtr, npzLen, 0, gNpzView)) return 0xDEAD0504;
  store<u8>(archivePtr + 64, savedByte);

  h = fnv1a64(h, <u64>npzLen);
  return h;
}
