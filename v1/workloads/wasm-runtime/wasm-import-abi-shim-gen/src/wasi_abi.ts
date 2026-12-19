// WASI preview-1 ABI errno codes
export const ESUCCESS: u16 = 0;
export const EBADF: u16 = 8;
export const EFAULT: u16 = 21;
export const EINVAL: u16 = 28;
export const ENOBUFS: u16 = 42;
export const ENOSYS: u16 = 52;
export const EOVERFLOW: u16 = 61;
export const EACCES: u16 = 2;

// ABI parameter value types
export const VAL_I32: u8 = 0x7f;
export const VAL_I64: u8 = 0x7e;
export const VAL_F32: u8 = 0x7d;
export const VAL_F64: u8 = 0x7c;

// ABI parameter semantic roles
export const ROLE_NONE: u8 = 0;
export const ROLE_FD: u8 = 1;
export const ROLE_IOV_PTR: u8 = 2;
export const ROLE_IOV_CNT: u8 = 3;
export const ROLE_PTR: u8 = 4;
export const ROLE_LEN: u8 = 5;
export const ROLE_SIZE_OUT: u8 = 6; // 4-byte aligned out-pointer
export const ROLE_U64_OUT: u8 = 7;  // 8-byte aligned out-pointer
export const ROLE_OFFSET64: u8 = 8;
export const ROLE_FLAGS: u8 = 9;

// WASI Rights bitmask
export const RIGHT_FD_READ: u64 = 1 << 1;
export const RIGHT_FD_SEEK: u64 = 1 << 2;
export const RIGHT_FD_WRITE: u64 = 1 << 6;
export const RIGHT_PATH_OPEN: u64 = 1 << 13;
export const RIGHT_ALL: u64 = 0xffffffffffffffff;

// WASI preview-1 function IDs
export const FN_FD_READ: u32 = 0;
export const FN_FD_WRITE: u32 = 1;
export const FN_FD_SEEK: u32 = 2;
export const FN_FD_CLOSE: u32 = 3;
export const FN_PATH_OPEN: u32 = 4;
export const FN_CLOCK_TIME_GET: u32 = 5;
export const FN_RANDOM_GET: u32 = 6;
export const FN_ENVIRON_SIZES_GET: u32 = 7;
export const NUM_WASI_FNS: u32 = 8;

export const MAX_IOVS: u32 = 256;
export const HOST_STAGING_CAP: u32 = 65536;
export const GUEST_ARENA_CAP: u32 = 65536;
export const MAX_FDS: u32 = 16;

// Static linear-memory regions (zero heap allocation, 100% idempotent)
// Guest sandbox memory window (64 KiB)
export const guestArenaPtr: usize = memory.data(65536);
// Host staging buffer for packed scatter-gather payload (64 KiB)
export const hostStagingPtr: usize = memory.data(65536);
// Host scatter-gather frame metadata table: up to 256 entries * 12 bytes (guestPtr, len, segCrc)
export const hostSegTablePtr: usize = memory.data(256 * 12);
// Simulated FD rights table: 16 entries * 16 bytes (open: u8, pad: [7]u8, rights: u64)
export const fdTablePtr: usize = memory.data(16 * 16);
// Call argument buffer: up to 12 args * 16 bytes (valType: u8, pad[7], value: u64)
export const callArgsPtr: usize = memory.data(12 * 16);
// Scratch 64-byte output slot for stats (totalBytes, packedLen, segCount, crc32)
export const outStatsPtr: usize = memory.data(64);

// Signature descriptors: max 8 params per function
// Packed statically in arrays (stride = 8)
const fnArity: StaticArray<u8> = [
  4, // fd_read(fd, iovs, iovs_len, nread_ptr)
  4, // fd_write(fd, iovs, iovs_len, nwritten_ptr)
  4, // fd_seek(fd, offset, whence, newoffset_ptr)
  1, // fd_close(fd)
  9, // path_open(dirfd, dirflags, path, path_len, oflags, fs_rights_base, fs_rights_inh, fdflags, opened_fd_ptr)
  3, // clock_time_get(id, precision, time_ptr)
  2, // random_get(buf, buf_len)
  2, // environ_sizes_get(environc_ptr, environ_buf_size_ptr)
];

const fnReqRights: StaticArray<u64> = [
  RIGHT_FD_READ,
  RIGHT_FD_WRITE,
  RIGHT_FD_SEEK,
  0,
  RIGHT_PATH_OPEN,
  0,
  0,
  0,
];

// Stride 10 per function for param types & roles
const PARAM_STRIDE: usize = 10;
const fnParamTypes: StaticArray<u8> = [
  // 0: fd_read
  VAL_I32, VAL_I32, VAL_I32, VAL_I32, 0, 0, 0, 0, 0, 0,
  // 1: fd_write
  VAL_I32, VAL_I32, VAL_I32, VAL_I32, 0, 0, 0, 0, 0, 0,
  // 2: fd_seek
  VAL_I32, VAL_I64, VAL_I32, VAL_I32, 0, 0, 0, 0, 0, 0,
  // 3: fd_close
  VAL_I32, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  // 4: path_open
  VAL_I32, VAL_I32, VAL_I32, VAL_I32, VAL_I32, VAL_I64, VAL_I64, VAL_I32, VAL_I32, 0,
  // 5: clock_time_get
  VAL_I32, VAL_I64, VAL_I32, 0, 0, 0, 0, 0, 0, 0,
  // 6: random_get
  VAL_I32, VAL_I32, 0, 0, 0, 0, 0, 0, 0, 0,
  // 7: environ_sizes_get
  VAL_I32, VAL_I32, 0, 0, 0, 0, 0, 0, 0, 0,
];

const fnParamRoles: StaticArray<u8> = [
  // 0: fd_read
  ROLE_FD, ROLE_IOV_PTR, ROLE_IOV_CNT, ROLE_SIZE_OUT, 0, 0, 0, 0, 0, 0,
  // 1: fd_write
  ROLE_FD, ROLE_IOV_PTR, ROLE_IOV_CNT, ROLE_SIZE_OUT, 0, 0, 0, 0, 0, 0,
  // 2: fd_seek
  ROLE_FD, ROLE_OFFSET64, ROLE_FLAGS, ROLE_U64_OUT, 0, 0, 0, 0, 0, 0,
  // 3: fd_close
  ROLE_FD, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  // 4: path_open
  ROLE_FD, ROLE_FLAGS, ROLE_PTR, ROLE_LEN, ROLE_FLAGS, ROLE_NONE, ROLE_NONE, ROLE_FLAGS, ROLE_SIZE_OUT, 0,
  // 5: clock_time_get
  ROLE_FLAGS, ROLE_OFFSET64, ROLE_U64_OUT, 0, 0, 0, 0, 0, 0, 0,
  // 6: random_get
  ROLE_PTR, ROLE_LEN, 0, 0, 0, 0, 0, 0, 0, 0,
  // 7: environ_sizes_get
  ROLE_SIZE_OUT, ROLE_SIZE_OUT, 0, 0, 0, 0, 0, 0, 0, 0,
];

@inline
export function fnvStep64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

@inline
export function crc32cUpdate(crc: u32, ptr: usize, len: u32): u32 {
  let c: u32 = crc ^ 0xffffffff;
  for (let i: u32 = 0; i < len; i++) {
    c ^= <u32>load<u8>(ptr + <usize>i);
    for (let b: i32 = 0; b < 8; b++) {
      const mask: u32 = (<u32>(0 - <i32>(c & 1)));
      c = (c >>> 1) ^ (0x82f63b78 & mask);
    }
  }
  return c ^ 0xffffffff;
}

export function resetFdTable(): void {
  for (let i: u32 = 0; i < MAX_FDS; i++) {
    const base = fdTablePtr + <usize>(i * 16);
    store<u8>(base, 0);
    store<u64>(base + 8, 0);
  }
  // fd 0: stdin (read), fd 1: stdout (write), fd 2: stderr (write), fd 3: preopen dir, fd 4: rw file
  setFd(0, true, RIGHT_FD_READ);
  setFd(1, true, RIGHT_FD_WRITE);
  setFd(2, true, RIGHT_FD_WRITE);
  setFd(3, true, RIGHT_PATH_OPEN | RIGHT_FD_READ);
  setFd(4, true, RIGHT_FD_READ | RIGHT_FD_WRITE | RIGHT_FD_SEEK);
}

@inline
export function setFd(fd: u32, open: bool, rights: u64): void {
  if (fd >= MAX_FDS) return;
  const base = fdTablePtr + <usize>(fd * 16);
  store<u8>(base, open ? 1 : 0);
  store<u64>(base + 8, rights);
}

@inline
export function checkFdRights(fd: u32, required: u64): u16 {
  if (fd >= MAX_FDS) return EBADF;
  const base = fdTablePtr + <usize>(fd * 16);
  if (load<u8>(base) == 0) return EBADF;
  const rights = load<u64>(base + 8);
  if ((rights & required) != required) return EACCES;
  return ESUCCESS;
}

// Returns effective linear memory upper bound in bytes via Wasm `memory.size`
@inline
export function currentMemoryBytes(): u64 {
  return (<u64>memory.size()) << 16;
}

// Validates a guest pointer+len range against both actual `memory.size()` and sandbox window
@inline
export function validateGuestRange(
  ptr: u32,
  len: u32,
  alignMask: u32,
  winBase: u32,
  winLimit: u64,
  wasmMemBytes: u64
): u16 {
  if ((ptr & alignMask) != 0) return EFAULT;
  const start64: u64 = <u64>ptr;
  const len64: u64 = <u64>len;
  const end64: u64 = start64 + len64;
  // Detect u32 wrap-around and out-of-Wasm-memory access
  if (end64 > 0x100000000 || end64 > wasmMemBytes) return EFAULT;
  if (start64 < <u64>winBase || end64 > winLimit) return EFAULT;
  return ESUCCESS;
}

// Validates a WASI `ciovec`/`iovec` array in guest linear memory (`{ ptr: u32, len: u32 }` * iovsLen)
export function validateIovecArray(
  iovsPtr: u32,
  iovsLen: u32,
  maxIovs: u32,
  winBase: u32,
  winSize: u32
): u16 {
  if (iovsLen > maxIovs) return EINVAL;
  const wasmBytes = currentMemoryBytes();
  const winLimit: u64 = <u64>winBase + <u64>winSize;
  const tableBytes64: u64 = <u64>iovsLen * 8;
  if (tableBytes64 > 0xffffffff) return EOVERFLOW;

  // Empty iovec array still requires aligned pointer inside valid address space when non-zero
  if ((iovsPtr & 3) != 0) return EFAULT;
  const errTable = validateGuestRange(
    iovsPtr,
    <u32>tableBytes64,
    3,
    winBase,
    winLimit,
    wasmBytes
  );
  if (errTable != ESUCCESS) return errTable;

  let totalBytes: u64 = 0;
  for (let i: u32 = 0; i < iovsLen; i++) {
    const entryAddr: usize = <usize>(iovsPtr + i * 8);
    const bufPtr: u32 = load<u32>(entryAddr);
    const bufLen: u32 = load<u32>(entryAddr + 4);

    // Every descriptor must stay within linear memory and sandbox window without u32 overflow
    const errBuf = validateGuestRange(bufPtr, bufLen, 0, winBase, winLimit, wasmBytes);
    if (errBuf != ESUCCESS) return errBuf;

    totalBytes += <u64>bufLen;
    if (totalBytes > 0x7fffffff) return EOVERFLOW;
  }

  store<u32>(outStatsPtr, <u32>totalBytes);
  store<u32>(outStatsPtr + 4, iovsLen);
  return ESUCCESS;
}

// Gathers validated `ciovec` descriptors into `hostStagingPtr`, recording per-segment metadata & CRC32C
export function packScatterGather(
  iovsPtr: u32,
  iovsLen: u32,
  winBase: u32,
  winSize: u32,
  hostCap: u32
): u16 {
  const err = validateIovecArray(iovsPtr, iovsLen, MAX_IOVS, winBase, winSize);
  if (err != ESUCCESS) return err;

  const totalBytes: u32 = load<u32>(outStatsPtr);
  if (totalBytes > hostCap) return ENOBUFS;

  let writeOff: u32 = 0;
  let fullCrc: u32 = 0;
  let nonEmptyCount: u32 = 0;

  for (let i: u32 = 0; i < iovsLen; i++) {
    const entryAddr: usize = <usize>(iovsPtr + i * 8);
    const bufPtr: u32 = load<u32>(entryAddr);
    const bufLen: u32 = load<u32>(entryAddr + 4);

    const segMetaAddr: usize = hostSegTablePtr + <usize>(i * 12);
    store<u32>(segMetaAddr, bufPtr);
    store<u32>(segMetaAddr + 4, bufLen);

    if (bufLen > 0) {
      nonEmptyCount++;
      const srcBase: usize = <usize>bufPtr;
      const dstBase: usize = hostStagingPtr + <usize>writeOff;

      // Copy 4-byte chunks where aligned/available, then tail bytes (no bulk-memory)
      let j: u32 = 0;
      while (j + 4 <= bufLen) {
        const w = load<u32>(srcBase + <usize>j);
        store<u32>(dstBase + <usize>j, w);
        j += 4;
      }
      while (j < bufLen) {
        store<u8>(dstBase + <usize>j, load<u8>(srcBase + <usize>j));
        j++;
      }

      const segCrc = crc32cUpdate(0, dstBase, bufLen);
      store<u32>(segMetaAddr + 8, segCrc);
      fullCrc = crc32cUpdate(fullCrc, dstBase, bufLen);
      writeOff += bufLen;
    } else {
      store<u32>(segMetaAddr + 8, 0);
    }
  }

  store<u32>(outStatsPtr, totalBytes);
  store<u32>(outStatsPtr + 4, writeOff);
  store<u32>(outStatsPtr + 8, nonEmptyCount);
  store<u32>(outStatsPtr + 12, fullCrc);
  return ESUCCESS;
}

// Scatters bytes from `hostStagingPtr` into destination `iovec` buffers in guest memory
export function unpackScatter(
  srcLen: u32,
  iovsPtr: u32,
  iovsLen: u32,
  winBase: u32,
  winSize: u32
): u16 {
  const err = validateIovecArray(iovsPtr, iovsLen, MAX_IOVS, winBase, winSize);
  if (err != ESUCCESS) return err;

  let readOff: u32 = 0;
  let rem: u32 = srcLen;
  let scatteredCrc: u32 = 0;

  for (let i: u32 = 0; i < iovsLen && rem > 0; i++) {
    const entryAddr: usize = <usize>(iovsPtr + i * 8);
    const bufPtr: u32 = load<u32>(entryAddr);
    const bufLen: u32 = load<u32>(entryAddr + 4);
    const chunk: u32 = bufLen < rem ? bufLen : rem;

    if (chunk > 0) {
      const srcBase: usize = hostStagingPtr + <usize>readOff;
      const dstBase: usize = <usize>bufPtr;
      let j: u32 = 0;
      while (j + 4 <= chunk) {
        store<u32>(dstBase + <usize>j, load<u32>(srcBase + <usize>j));
        j += 4;
      }
      while (j < chunk) {
        store<u8>(dstBase + <usize>j, load<u8>(srcBase + <usize>j));
        j++;
      }
      scatteredCrc = crc32cUpdate(scatteredCrc, dstBase, chunk);
      readOff += chunk;
      rem -= chunk;
    }
  }

  store<u32>(outStatsPtr + 16, readOff);
  store<u32>(outStatsPtr + 20, scatteredCrc);
  return ESUCCESS;
}

@inline
export function setCallArgI32(idx: u32, val: u32): void {
  const p = callArgsPtr + <usize>(idx * 16);
  store<u8>(p, VAL_I32);
  store<u64>(p + 8, <u64>val);
}

@inline
export function setCallArgI64(idx: u32, val: u64): void {
  const p = callArgsPtr + <usize>(idx * 16);
  store<u8>(p, VAL_I64);
  store<u64>(p + 8, val);
}

// Validates a full WASI import ABI invocation against signature table, fd rights, alignment, and iovec/ptr bounds
export function validateAndMarshalAbiCall(
  fnId: u32,
  argc: u32,
  winBase: u32,
  winSize: u32
): u16 {
  if (fnId >= NUM_WASI_FNS) return ENOSYS;
  const expectedArity: u32 = <u32>unchecked(fnArity[<i32>fnId]);
  if (argc != expectedArity) return EINVAL;

  const wasmBytes = currentMemoryBytes();
  const winLimit: u64 = <u64>winBase + <u64>winSize;
  const baseIdx: usize = <usize>fnId * PARAM_STRIDE;

  let digest: u64 = 0xcbf29ce484222325 ^ (<u64>fnId << 32) ^ <u64>argc;
  let pendingPtr: u32 = 0;
  let hasPendingPtr: bool = false;
  let pendingIovPtr: u32 = 0;
  let hasPendingIovPtr: bool = false;

  for (let i: u32 = 0; i < argc; i++) {
    const argAddr: usize = callArgsPtr + <usize>(i * 16);
    const argTy: u8 = load<u8>(argAddr);
    const argVal: u64 = load<u64>(argAddr + 8);

    const expTy: u8 = unchecked(fnParamTypes[<i32>(baseIdx + <usize>i)]);
    const role: u8 = unchecked(fnParamRoles[<i32>(baseIdx + <usize>i)]);
    if (argTy != expTy) return EINVAL;

    digest = fnvStep64(digest, argVal ^ (<u64>role << 56));

    const v32: u32 = <u32>argVal;
    if (role == ROLE_FD) {
      const req = unchecked(fnReqRights[<i32>fnId]);
      const fdErr = checkFdRights(v32, req);
      if (fdErr != ESUCCESS) return fdErr;
    } else if (role == ROLE_IOV_PTR) {
      pendingIovPtr = v32;
      hasPendingIovPtr = true;
    } else if (role == ROLE_IOV_CNT) {
      if (!hasPendingIovPtr) return EINVAL;
      const iovErr = packScatterGather(pendingIovPtr, v32, winBase, winSize, HOST_STAGING_CAP);
      if (iovErr != ESUCCESS) return iovErr;
      hasPendingIovPtr = false;
      digest = fnvStep64(digest, <u64>load<u32>(outStatsPtr + 12));
    } else if (role == ROLE_PTR) {
      pendingPtr = v32;
      hasPendingPtr = true;
    } else if (role == ROLE_LEN) {
      if (!hasPendingPtr) return EINVAL;
      const pErr = validateGuestRange(pendingPtr, v32, 0, winBase, winLimit, wasmBytes);
      if (pErr != ESUCCESS) return pErr;
      hasPendingPtr = false;
    } else if (role == ROLE_SIZE_OUT) {
      const sErr = validateGuestRange(v32, 4, 3, winBase, winLimit, wasmBytes);
      if (sErr != ESUCCESS) return sErr;
    } else if (role == ROLE_U64_OUT) {
      const uErr = validateGuestRange(v32, 8, 7, winBase, winLimit, wasmBytes);
      if (uErr != ESUCCESS) return uErr;
    }
  }

  store<u64>(outStatsPtr + 24, digest);
  return ESUCCESS;
}
