// JVM Class Hierarchy, Nominal Subtype Display, VTables, ITables,
// Method Area, Constant Pool, and Exception Tables.
// Uses Wasm 3.0 relaxed-SIMD (v128.relaxed_laneselect, v128.relaxed_swizzle)
// for fast vectorized subtype-display and interface-dispatch lookups.

export const MAX_CLASSES: i32 = 64;
export const MAX_METHODS: i32 = 128;
export const MAX_CODE_BYTES: i32 = 32768;
export const MAX_EX_ENTRIES: i32 = 256;
export const MAX_CONST_POOL: i32 = 256;
export const MAX_STATICS: i32 = 128;

// Built-in well-known class IDs
export const CLS_OBJECT: i32 = 0;
export const CLS_THROWABLE: i32 = 1;
export const CLS_RUNTIME_EXC: i32 = 2;
export const CLS_ARITH_EXC: i32 = 3;
export const CLS_AIOOB_EXC: i32 = 4;
export const CLS_NPE_EXC: i32 = 5;
export const CLS_CCE_EXC: i32 = 6;

// Interfaces
export const CLS_IFACE_COMPUTABLE: i32 = 7;
export const CLS_IFACE_COMPARABLE: i32 = 8;
export const CLS_IFACE_TRANSFORMABLE: i32 = 9;

// Domain classes
export const CLS_SHAPE: i32 = 10;
export const CLS_CIRCLE: i32 = 11;
export const CLS_RECT: i32 = 12;
export const CLS_TRIANGLE: i32 = 13;
export const CLS_POLYGON: i32 = 14;

export const CLS_EXPR: i32 = 15;
export const CLS_CONST_EXPR: i32 = 16;
export const CLS_ADD_EXPR: i32 = 17;
export const CLS_MUL_EXPR: i32 = 18;
export const CLS_DIV_EXPR: i32 = 19;

export const CLS_TREE_NODE: i32 = 20;
export const CLS_LIST_NODE: i32 = 21;
export const CLS_INT_ARRAY: i32 = 22;
export const CLS_REF_ARRAY: i32 = 23;

// Class struct layout (128 bytes per class, 16-byte aligned for v128):
//   0: superId (i32)
//   4: depth (i32)
//   8: fieldCount (i32)
//  12: isInterface (i32)
//  16..47: superDisplay[8] (8 x i32 = two v128 vectors of ancestor class IDs)
//  48..63: ifaceIds[4] (4 x i32 = one v128 vector of implemented interface IDs)
//  64..95: vtable[8] (8 x i32 virtual method IDs)
//  96..127: itable[8] (8 x i32 interface method IDs indexed by interface slot)
const CLS_STRIDE: usize = 128;
const clsBuf: usize = memory.data(64 * 128);

// Method struct layout (32 bytes per method):
//   0: ownerClassId (i32)
//   4: maxLocals (i32)
//   8: argCount (i32)
//  12: codeOff (i32)
//  16: codeLen (i32)
//  20: exOff (i32)
//  24: exLen (i32)
//  28: flags (i32)
const MTH_STRIDE: usize = 32;
const mthBuf: usize = memory.data(128 * 32);

// Bytecode method area
export const codeBuf: usize = memory.data(32768);
export let codeCursor: i32 = 0;

// Exception table entries (16 bytes each: startPc, endPc, handlerPc, catchClassId)
const EX_STRIDE: usize = 16;
const exBuf: usize = memory.data(256 * 16);
export let exCursor: i32 = 0;

// Constant pool & static fields
const cpBuf: usize = memory.data(256 * 4);
const staticBuf: usize = memory.data(128 * 4);

// Swizzle shuffle table for interface slot lookup (strictly in 0..15 for determinism)
const swizzleIdxBuf: usize = memory.data(16);

export function resetClassMeta(): void {
  memory.fill(clsBuf, 0xff, 64 * 128);
  memory.fill(mthBuf, 0, 128 * 32);
  memory.fill(codeBuf, 0, 32768);
  memory.fill(exBuf, 0, 256 * 16);
  memory.fill(cpBuf, 0, 256 * 4);
  memory.fill(staticBuf, 0, 128 * 4);
  codeCursor = 0;
  exCursor = 0;
  // Identity-rotated permutation bytes strictly in [0..15]
  for (let i: i32 = 0; i < 16; i++) {
    store<u8>(swizzleIdxBuf + <usize>i, <u8>i);
  }
}

export function defineClass(
  classId: i32,
  superId: i32,
  fieldCount: i32,
  isInterface: i32
): void {
  const base = clsBuf + <usize>classId * CLS_STRIDE;
  store<i32>(base + 0, superId);
  store<i32>(base + 8, fieldCount);
  store<i32>(base + 12, isInterface);

  // Build Cohen's nominal subtype display (ancestor chain)
  if (superId < 0) {
    store<i32>(base + 4, 0);
    store<i32>(base + 16, classId);
    for (let i: i32 = 1; i < 8; i++) {
      store<i32>(base + 16 + <usize>(i << 2), -1);
    }
    for (let i: i32 = 0; i < 4; i++) {
      store<i32>(base + 48 + <usize>(i << 2), -1);
    }
    for (let i: i32 = 0; i < 8; i++) {
      store<i32>(base + 64 + <usize>(i << 2), -1);
      store<i32>(base + 96 + <usize>(i << 2), -1);
    }
  } else {
    const sbase = clsBuf + <usize>superId * CLS_STRIDE;
    const sdepth = load<i32>(sbase + 4);
    const depth = sdepth + 1;
    store<i32>(base + 4, depth);
    // Copy superDisplay, ifaceIds, vtable, itable from superclass
    memory.copy(base + 16, sbase + 16, 32);
    memory.copy(base + 48, sbase + 48, 16);
    memory.copy(base + 64, sbase + 64, 32);
    memory.copy(base + 96, sbase + 96, 32);
    if (depth < 8) {
      store<i32>(base + 16 + <usize>(depth << 2), classId);
    }
  }
}

export function addInterface(classId: i32, slot: i32, ifaceId: i32): void {
  const base = clsBuf + <usize>classId * CLS_STRIDE;
  store<i32>(base + 48 + <usize>(slot << 2), ifaceId);
}

export function setVTable(classId: i32, slot: i32, methodId: i32): void {
  const base = clsBuf + <usize>classId * CLS_STRIDE;
  store<i32>(base + 64 + <usize>(slot << 2), methodId);
}

export function setITable(classId: i32, slot: i32, methodId: i32): void {
  const base = clsBuf + <usize>classId * CLS_STRIDE;
  store<i32>(base + 96 + <usize>(slot << 2), methodId);
}

@inline
export function getFieldCount(classId: i32): i32 {
  return load<i32>(clsBuf + <usize>classId * CLS_STRIDE + 8);
}

@inline
export function resolveVirtual(classId: i32, vslot: i32): i32 {
  return load<i32>(clsBuf + <usize>classId * CLS_STRIDE + 64 + <usize>(vslot << 2));
}

/// Wasm 3.0 relaxed-SIMD subtype check (`instanceof`, `checkcast`, exception catch match).
/// Compares target classId against all 8 ancestor display entries and 4 interface entries
/// in parallel using `v128.relaxed_laneselect` and `v128.relaxed_swizzle`!
export function isSubtype(subClassId: i32, targetClassId: i32): bool {
  if (subClassId < 0 || targetClassId < 0) return false;
  if (subClassId == targetClassId) return true;
  if (targetClassId == CLS_OBJECT) return true;

  const base = clsBuf + <usize>subClassId * CLS_STRIDE;
  const targetVec = v128.splat<i32>(targetClassId);
  const ones = v128.splat<i32>(1);
  const zeros = v128.splat<i32>(0);

  // Check ancestor display lanes [0..3] and [4..7]
  const disp0 = v128.load(base + 16);
  const disp1 = v128.load(base + 32);
  const ifaces = v128.load(base + 48);

  // Strict 0 / -1 masks from i32x4.eq guarantee bit-exact relaxed_laneselect across all CPUs!
  const m0 = i32x4.eq(disp0, targetVec);
  const m1 = i32x4.eq(disp1, targetVec);
  const m2 = i32x4.eq(ifaces, targetVec);

  const hit0 = v128.relaxed_laneselect<i32>(ones, zeros, m0);
  const hit1 = v128.relaxed_laneselect<i32>(ones, zeros, m1);
  const hit2 = v128.relaxed_laneselect<i32>(ones, zeros, m2);

  const combined = v128.or(v128.or(hit0, hit1), hit2);
  // Permute with valid 0..15 indices via relaxed_swizzle (bit-exact across V8 & Wasmtime)
  const perm = v128.load(swizzleIdxBuf);
  const swiz = v128.relaxed_swizzle(combined, perm);
  return v128.any_true(swiz);
}

/// Interface dispatch (`INVOKEINTERFACE`) verifying interface conformance via relaxed-SIMD
/// and selecting the target method ID from the class's itable.
export function resolveInterface(classId: i32, ifaceId: i32, islot: i32): i32 {
  const base = clsBuf + <usize>classId * CLS_STRIDE;
  const ifaces = v128.load(base + 48);
  const mask = i32x4.eq(ifaces, v128.splat<i32>(ifaceId));
  const foundVec = v128.relaxed_laneselect<i32>(
    v128.splat<i32>(1),
    v128.splat<i32>(0),
    mask
  );
  if (!v128.any_true(foundVec)) return -1;
  return load<i32>(base + 96 + <usize>(islot << 2));
}

export function defineMethod(
  methodId: i32,
  ownerClassId: i32,
  maxLocals: i32,
  argCount: i32,
  codeOff: i32,
  codeLen: i32,
  exOff: i32,
  exLen: i32
): void {
  const base = mthBuf + <usize>methodId * MTH_STRIDE;
  store<i32>(base + 0, ownerClassId);
  store<i32>(base + 4, maxLocals);
  store<i32>(base + 8, argCount);
  store<i32>(base + 12, codeOff);
  store<i32>(base + 16, codeLen);
  store<i32>(base + 20, exOff);
  store<i32>(base + 24, exLen);
  store<i32>(base + 28, 0);
}

@inline export function mthMaxLocals(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 4); }
@inline export function mthArgCount(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 8); }
@inline export function mthCodeOff(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 12); }
@inline export function mthCodeLen(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 16); }
@inline export function mthExOff(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 20); }
@inline export function mthExLen(m: i32): i32 { return load<i32>(mthBuf + <usize>m * MTH_STRIDE + 24); }

export function addExHandler(startPc: i32, endPc: i32, handlerPc: i32, catchClassId: i32): i32 {
  const idx = exCursor;
  const base = exBuf + <usize>idx * EX_STRIDE;
  store<i32>(base + 0, startPc);
  store<i32>(base + 4, endPc);
  store<i32>(base + 8, handlerPc);
  store<i32>(base + 12, catchClassId);
  exCursor = idx + 1;
  return idx;
}

export function findExHandler(methodId: i32, pc: i32, thrownClassId: i32): i32 {
  const off = mthExOff(methodId);
  const len = mthExLen(methodId);
  for (let i: i32 = 0; i < len; i++) {
    const base = exBuf + <usize>(off + i) * EX_STRIDE;
    const startPc = load<i32>(base + 0);
    const endPc = load<i32>(base + 4);
    if (pc >= startPc && pc < endPc) {
      const catchCls = load<i32>(base + 12);
      if (catchCls < 0 || isSubtype(thrownClassId, catchCls)) {
        return load<i32>(base + 8);
      }
    }
  }
  return -1;
}

@inline export function setConst(idx: i32, val: i32): void {
  store<i32>(cpBuf + <usize>(idx << 2), val);
}
@inline export function getConst(idx: i32): i32 {
  return load<i32>(cpBuf + <usize>(idx << 2));
}
@inline export function setStatic(idx: i32, val: i32): void {
  store<i32>(staticBuf + <usize>(idx << 2), val);
}
@inline export function getStatic(idx: i32): i32 {
  return load<i32>(staticBuf + <usize>(idx << 2));
}

export function advanceCodeCursor(n: i32): i32 {
  const start = codeCursor;
  codeCursor += n;
  return start;
}
