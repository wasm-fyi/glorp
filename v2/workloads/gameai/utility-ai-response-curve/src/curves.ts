export const CURVE_LINEAR: i32 = 0;
export const CURVE_POWER: i32 = 1;
export const CURVE_LOGISTIC: i32 = 2;
export const CURVE_LOGIT: i32 = 3;
export const CURVE_STEP: i32 = 4;

@inline
export function clamp01(x: f32): f32 {
  if (x < <f32>0.0) return <f32>0.0;
  if (x > <f32>1.0) return <f32>1.0;
  return x;
}

// Evaluates a parameterized response curve on a normalized input x in [0, 1].
@inline
export function evalResponseCurve(
  curveType: i32,
  x: f32,
  m: f32,
  k: f32,
  c: f32,
  b: f32
): f32 {
  let y: f32 = <f32>0.0;
  if (curveType == CURVE_LINEAR) {
    y = m * (x - c) + b;
  } else if (curveType == CURVE_POWER) {
    const dx = Mathf.max(<f32>0.0, x - c);
    y = m * Mathf.pow(dx, k) + b;
  } else if (curveType == CURVE_LOGISTIC) {
    // Sigmoid: b + m / (1 + exp(-k * (x - c)))
    const arg = Mathf.min(Mathf.max(-k * (x - c), <f32>-20.0), <f32>20.0);
    y = b + m / (<f32>1.0 + Mathf.exp(arg));
  } else if (curveType == CURVE_LOGIT) {
    // Inverse-S steep edge transition
    const xc = Mathf.min(Mathf.max(x, <f32>0.01), <f32>0.99);
    const l = Mathf.log(xc / (<f32>1.0 - xc));
    y = b + m * (<f32>0.5 + k * l * <f32>0.12);
  } else {
    // Smooth threshold step
    y = x >= c ? b + m : b;
  }
  return clamp01(y);
}

// Normalizes 4 raw blackboard inputs simultaneously with SIMD128 f32x4.
@inline
export function normalizeInputs4SIMD(
  rawPtr: usize,
  minPtr: usize,
  invSpanPtr: usize,
  outPtr: usize
): void {
  const vRaw = v128.load(rawPtr);
  const vMin = v128.load(minPtr);
  const vInv = v128.load(invSpanPtr);
  const vZero = f32x4.splat(<f32>0.0);
  const vOne = f32x4.splat(<f32>1.0);
  const norm = f32x4.min(
    vOne,
    f32x4.max(vZero, f32x4.mul(f32x4.sub(vRaw, vMin), vInv))
  );
  v128.store(outPtr, norm);
}

// Dave Mark's dual-utility geometric compensation factor for 4 consideration scores
// stored in `scoresPtr`: prevents multiplicative collapse on 4-factor behaviors.
@inline
export function compensateAndMultiply4(scoresPtr: usize): f32 {
  const modFactor: f32 = <f32>0.75; // 1.0 - 1.0 / 4.0
  let prod: f32 = <f32>1.0;
  for (let i: i32 = 0; i < 4; i++) {
    const s = load<f32>(scoresPtr + <usize>(i << 2));
    if (s <= <f32>0.0001) return <f32>0.0;
    const makeUp = (<f32>1.0 - s) * modFactor;
    const compensated = s + makeUp * s;
    prod *= compensated;
  }
  return clamp01(prod);
}
