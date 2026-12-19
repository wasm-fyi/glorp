// RISC-V Vector (RVV 1.0) Architectural State (VLEN = 256 bits = 32 bytes/reg)

export const VLEN_BITS: u32 = 256;
export const VLEN_BYTES: u32 = 32;
export const NUM_VREGS: u32 = 32;
export const RAM_SIZE: u32 = 65536;
export const PROG_WORDS: u32 = 512;

// Static memory buffers (zero GC allocation, 100% idempotent reset)
export const vregPtr: usize = memory.data(NUM_VREGS * VLEN_BYTES); // 1024 bytes
export const xregPtr: usize = memory.data(32 * 4);                   // 128 bytes
export const ramPtr: usize = memory.data(RAM_SIZE);                  // 65536 bytes
export const progPtr: usize = memory.data(PROG_WORDS * 4);           // 2048 bytes
export const scratchPtr: usize = memory.data(256);                   // 256 bytes

// CSRs & CPU state
export let pc: u32 = 0;
export let halted: bool = false;
export let csrVtype: u32 = 0;
export let csrVl: u32 = 0;
export let csrVstart: u32 = 0;
export let csrVxsat: u32 = 0;
export let csrVxrm: u32 = 0;

// Telemetry counters
export let statInstrs: u64 = 0;
export let statVecOps: u64 = 0;
export let statLmulStripes: u64 = 0;
export let statReductions: u64 = 0;
export let statTailAgnosticFills: u64 = 0;
export let statMaskSkipped: u64 = 0;
export let statMemVecBytes: u64 = 0;

export function resetState(): void {
  memory.fill(vregPtr, 0, NUM_VREGS * VLEN_BYTES);
  memory.fill(xregPtr, 0, 32 * 4);
  memory.fill(ramPtr, 0, RAM_SIZE);
  memory.fill(progPtr, 0, PROG_WORDS * 4);
  memory.fill(scratchPtr, 0, 256);
  pc = 0;
  halted = false;
  csrVtype = 0;
  csrVl = 0;
  csrVstart = 0;
  csrVxsat = 0;
  csrVxrm = 0;
  statInstrs = 0;
  statVecOps = 0;
  statLmulStripes = 0;
  statReductions = 0;
  statTailAgnosticFills = 0;
  statMaskSkipped = 0;
  statMemVecBytes = 0;
}

@inline export function setPc(v: u32): void { pc = v; }
@inline export function setHalted(v: bool): void { halted = v; }
@inline export function setVtype(v: u32): void { csrVtype = v; }
@inline export function setVl(v: u32): void { csrVl = v; }
@inline export function setVstart(v: u32): void { csrVstart = v; }
@inline export function setVxsat(v: u32): void { csrVxsat = v; }
@inline export function setVxrm(v: u32): void { csrVxrm = v; }

@inline export function incInstrs(): void { statInstrs++; }
@inline export function incVecOps(): void { statVecOps++; }
@inline export function incLmulStripes(n: u64 = 1): void { statLmulStripes += n; }
@inline export function incReductions(): void { statReductions++; }
@inline export function incTailFills(n: u64 = 1): void { statTailAgnosticFills += n; }
@inline export function incMaskSkipped(n: u64 = 1): void { statMaskSkipped += n; }
@inline export function incMemVecBytes(n: u64): void { statMemVecBytes += n; }

@inline export function getX(r: u32): u32 {
  if (r == 0) return 0;
  return load<u32>(xregPtr + (<usize>(r & 31) << 2));
}

@inline export function setX(r: u32, val: u32): void {
  if (r == 0) return;
  store<u32>(xregPtr + (<usize>(r & 31) << 2), val);
}

@inline export function ramLoad8(addr: u32): u8 {
  return load<u8>(ramPtr + <usize>(addr & (RAM_SIZE - 1)));
}

@inline export function ramStore8(addr: u32, v: u8): void {
  store<u8>(ramPtr + <usize>(addr & (RAM_SIZE - 1)), v);
}

@inline export function ramLoad16(addr: u32): u16 {
  let a = addr & (RAM_SIZE - 1);
  if (a + 1 < RAM_SIZE) return load<u16>(ramPtr + <usize>a);
  return <u16>ramLoad8(a) | (<u16>ramLoad8(a + 1) << 8);
}

@inline export function ramStore16(addr: u32, v: u16): void {
  let a = addr & (RAM_SIZE - 1);
  if (a + 1 < RAM_SIZE) {
    store<u16>(ramPtr + <usize>a, v);
  } else {
    ramStore8(a, <u8>(v & 0xFF));
    ramStore8(a + 1, <u8>(v >> 8));
  }
}

@inline export function ramLoad32(addr: u32): u32 {
  let a = addr & (RAM_SIZE - 1);
  if (a + 3 < RAM_SIZE) return load<u32>(ramPtr + <usize>a);
  return <u32>ramLoad16(a) | (<u32>ramLoad16(a + 2) << 16);
}

@inline export function ramStore32(addr: u32, v: u32): void {
  let a = addr & (RAM_SIZE - 1);
  if (a + 3 < RAM_SIZE) {
    store<u32>(ramPtr + <usize>a, v);
  } else {
    ramStore16(a, <u16>(v & 0xFFFF));
    ramStore16(a + 2, <u16>(v >> 16));
  }
}

// Decode vtype fields per RVV 1.0 spec
@inline export function vtypeVill(vt: u32): bool { return (vt & 0x80000000) != 0; }
@inline export function vtypeVma(vt: u32): bool { return (vt & 0x80) != 0; }
@inline export function vtypeVta(vt: u32): bool { return (vt & 0x40) != 0; }
@inline export function vtypeVsewBits(vt: u32): u32 {
  let enc = (vt >> 3) & 7;
  if (enc == 0) return 8;
  if (enc == 1) return 16;
  if (enc == 2) return 32;
  if (enc == 3) return 64;
  return 0;
}

// Returns LMUL scaled by 8 (1 = 1/8, 2 = 1/4, 4 = 1/2, 8 = 1, 16 = 2, 32 = 4, 64 = 8)
@inline export function vtypeLmul8(vt: u32): u32 {
  let enc = vt & 7;
  if (enc == 0) return 8;   // m1
  if (enc == 1) return 16;  // m2
  if (enc == 2) return 32;  // m4
  if (enc == 3) return 64;  // m8
  if (enc == 5) return 4;   // mf2
  if (enc == 6) return 2;   // mf4
  if (enc == 7) return 1;   // mf8
  return 0;
}

export function computeVlmax(vt: u32): u32 {
  if (vtypeVill(vt)) return 0;
  let sew = vtypeVsewBits(vt);
  let lmul8 = vtypeLmul8(vt);
  if (sew == 0 || lmul8 == 0) return 0;
  // VLMAX = (VLEN * LMUL) / SEW = (256 * lmul8) / (8 * sew) = (32 * lmul8) / sew
  let num: u32 = 32 * lmul8;
  if (num < sew) return 0; // illegal combination (e.g. SEW=64, LMUL=1/8)
  return num / sew;
}
