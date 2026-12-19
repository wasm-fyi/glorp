export const LUT_STEPS: i32 = 256;
const QUARTER_LUT_PTR = memory.data((LUT_STEPS + 1) * 4);
const HALF_PI_F32: f32 = 1.57079632679;

export function initQuarterWaveLut(): void {
  for (let i: i32 = 0; i <= LUT_STEPS; i++) {
    const phase: f32 = (<f32>i / <f32>LUT_STEPS) * HALF_PI_F32;
    store<f32>(QUARTER_LUT_PTR + (<usize>i << 2), Mathf.sin(phase));
  }
}

@inline
export function lookupQuarterSin(t01: f32): f32 {
  let t: f32 = t01;
  if (t <= 0.0) return 0.0;
  if (t >= 1.0) return 1.0;
  const scaled: f32 = t * <f32>LUT_STEPS;
  const idx: i32 = <i32>scaled;
  const frac: f32 = scaled - <f32>idx;
  const v0: f32 = load<f32>(QUARTER_LUT_PTR + (<usize>idx << 2));
  const v1: f32 = load<f32>(QUARTER_LUT_PTR + (<usize>(idx + 1) << 2));
  return v0 + (v1 - v0) * frac;
}

@inline
export function equalPowerGainA(t01: f32): f32 {
  return lookupQuarterSin(1.0 - t01);
}

@inline
export function equalPowerGainB(t01: f32): f32 {
  return lookupQuarterSin(t01);
}

export function verifyEqualPowerIdentity(): bool {
  for (let i: i32 = 0; i <= 1024; i++) {
    const t: f32 = <f32>i / 1024.0;
    const ga: f32 = equalPowerGainA(t);
    const gb: f32 = equalPowerGainB(t);
    const pwr: f32 = ga * ga + gb * gb;
    if (Mathf.abs(pwr - 1.0) > 1e-4) {
      return false;
    }
  }
  return true;
}
