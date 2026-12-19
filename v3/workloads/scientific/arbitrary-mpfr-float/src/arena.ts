// Static arena buffers for 256-bit MPFR registers, scratch limb accumulators,
// and precomputed CORDIC arctangent tables.
// Zero dynamic allocations so repeated benchmark() calls are 100% idempotent.

export const MPFR_LIMBS: i32 = 8; // 8 x u32 = 256-bit significand
export const MPFR_BITS: i32 = 256;
export const MPFR_SLOT_BYTES: i32 = 48;
// MpfrFloat layout (48 bytes):
//   +0 : sign  (i32: 0 = +, 1 = -)
//   +4 : flags (i32: 0 = normal, 1 = zero, 2 = inf, 3 = nan)
//   +8 : exp   (i32: unbiased binary exponent, value = (-1)^sign * 0.m * 2^exp, m in [0.5, 1))
//  +12 : guard (u32: round/sticky metadata from last op)
//  +16..47 : limbs[8] (u32[8], little-endian: limb[0]=LSW .. limb[7]=MSW, bit 31 of limb[7] == 1)

export const FLAG_NORMAL: i32 = 0;
export const FLAG_ZERO: i32 = 1;
export const FLAG_INF: i32 = 2;
export const FLAG_NAN: i32 = 3;

export const MAX_SLOTS: i32 = 128;
export const SLOTS_PTR: usize = memory.data(128 * 48);

// Scratch 17-limb (544-bit) buffers for aligned addition, multiplication, and division
export const SCRATCH_A_PTR: usize = memory.data(20 * 4);
export const SCRATCH_B_PTR: usize = memory.data(20 * 4);
export const SCRATCH_PROD_PTR: usize = memory.data(20 * 4);
export const SCRATCH_REM_PTR: usize = memory.data(20 * 4);
export const SCRATCH_QUOT_PTR: usize = memory.data(20 * 4);

// Fixed-point CORDIC workspace (96 bytes state + 64 bytes temp) & 64 x 32-byte atan table
export const CORDIC_STATE_PTR: usize = memory.data(128);
export const CORDIC_TMP_PTR: usize = memory.data(96);
export const CORDIC_ATAN_PTR: usize = memory.data(64 * 32);

export const REG_BASE_TEMP: i32 = 64; // slots 64..127 reserved for math helpers

export function slotPtr(id: i32): usize {
  return SLOTS_PTR + <usize>(id * MPFR_SLOT_BYTES);
}

export function arenaReset(): void {
  memory.fill(SLOTS_PTR, 0, MAX_SLOTS * MPFR_SLOT_BYTES);
  memory.fill(SCRATCH_A_PTR, 0, 20 * 4);
  memory.fill(SCRATCH_B_PTR, 0, 20 * 4);
  memory.fill(SCRATCH_PROD_PTR, 0, 20 * 4);
  memory.fill(SCRATCH_REM_PTR, 0, 20 * 4);
  memory.fill(SCRATCH_QUOT_PTR, 0, 20 * 4);
  memory.fill(CORDIC_STATE_PTR, 0, 128);
  memory.fill(CORDIC_TMP_PTR, 0, 96);
  memory.fill(CORDIC_ATAN_PTR, 0, 64 * 32);
}
