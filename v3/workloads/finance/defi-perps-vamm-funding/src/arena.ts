export const MAX_TRADERS: i32 = 128;

// Stride-aligned static buffers in linear memory (100% resettable, zero GC leak)
// Each f64 array: 128 * 8 = 1024 bytes; f32 array: 128 * 4 = 512 bytes; i32 array: 512 bytes
export const POS_SIZE_PTR: usize = memory.data(1024);        // f64[128] signed base size (+long, -short)
export const POS_NOTIONAL_PTR: usize = memory.data(1024);    // f64[128] entry quote notional (signed)
export const POS_COLLATERAL_PTR: usize = memory.data(1024);  // f64[128] margin collateral
export const POS_LAST_FUND_PTR: usize = memory.data(1024);   // f64[128] last cumulative funding index
export const POS_ACTIVE_PTR: usize = memory.data(512);       // i32[128] 1 if open, 0 if closed

// Packed f32 arrays for 4-wide relaxed-SIMD margin & PnL scanning
export const F32_SIZE_PTR: usize = memory.data(512);
export const F32_ENTRY_PTR: usize = memory.data(512);
export const F32_COLLAT_PTR: usize = memory.data(512);
export const F32_EQUITY_PTR: usize = memory.data(512);
export const F32_LEVERAGE_PTR: usize = memory.data(512);
export const F32_ADL_SCORE_PTR: usize = memory.data(512);

// Binary max-heap arrays for ADL ranking (128 capacity)
export const HEAP_IDX_PTR: usize = memory.data(512);
export const HEAP_SCORE_PTR: usize = memory.data(512);

export function resetArena(): void {
  memory.fill(POS_SIZE_PTR, 0, 1024);
  memory.fill(POS_NOTIONAL_PTR, 0, 1024);
  memory.fill(POS_COLLATERAL_PTR, 0, 1024);
  memory.fill(POS_LAST_FUND_PTR, 0, 1024);
  memory.fill(POS_ACTIVE_PTR, 0, 512);
  memory.fill(F32_SIZE_PTR, 0, 512);
  memory.fill(F32_ENTRY_PTR, 0, 512);
  memory.fill(F32_COLLAT_PTR, 0, 512);
  memory.fill(F32_EQUITY_PTR, 0, 512);
  memory.fill(F32_LEVERAGE_PTR, 0, 512);
  memory.fill(F32_ADL_SCORE_PTR, 0, 512);
}
