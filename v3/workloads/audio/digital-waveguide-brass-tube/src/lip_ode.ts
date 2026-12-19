// Physical brass embouchure nonlinear lip-valve ODE (Adachi & Sato / Elliott-Bowsher):
// Models lip mass-spring-damper displacement `y` and velocity `v`, coupled via
// nonlinear Bernoulli pressure drop across the lip opening and mouthpiece impedance Z0.

export class LipState {
  y: f32 = 0.0002;     // lip vertical displacement (m)
  v: f32 = 0.0;        // lip velocity (m/s)
  pMouth: f32 = 0.0;   // blowing pressure (normalized)
  lipFreq: f32 = 233.08; // resonant lip tension frequency (Hz)
  qFactor: f32 = 5.5;  // embouchure Q factor
  z0: f32 = 1.0;       // mouthpiece characteristic impedance
}

export function lipReset(
  lip: LipState,
  freqHz: f32,
  qFactor: f32,
  z0: f32
): void {
  lip.y = <f32>0.0002;
  lip.v = <f32>0.0;
  lip.pMouth = <f32>0.0;
  lip.lipFreq = freqHz;
  lip.qFactor = qFactor;
  lip.z0 = z0;
}

/**
 * Advances the nonlinear lip-reed valve ODE by 1 audio sample (dt = 1/48000 s)
 * using 2 substeps for crisp high-frequency stability, given the incoming
 * backward traveling wave `pBack` from the mouthpiece bore junction.
 * Returns the new outgoing forward pressure wave `pFwd` injected into the bore.
 */
export function lipStepSample(
  lip: LipState,
  pMouthTarget: f32,
  pBack: f32,
  dt: f32
): f32 {
  // Smooth blowing pressure envelope
  lip.pMouth += (pMouthTarget - lip.pMouth) * <f32>0.025;

  const omega = <f32>6.28318530718 * lip.lipFreq;
  const omega2 = omega * omega;
  const damp = omega / lip.qFactor;
  const subDt = dt * <f32>0.5;

  let y = lip.y;
  let v = lip.v;
  let pFwd: f32 = 0.0;

  for (let sub: i32 = 0; sub < 2; sub++) {
    // Mouthpiece pressure is sum of outgoing & incoming traveling waves
    // Approx p_mp ≈ 2 * pBack + Z0 * u_lip
    const yOpen = y + <f32>0.00035;
    const slit = yOpen > <f32>0.0 ? yOpen : <f32>0.0;
    const pDiff = lip.pMouth - (<f32>2.0 * pBack);
    const signP: f32 = pDiff >= <f32>0.0 ? <f32>1.0 : <f32>-1.0;
    const absP = Mathf.abs(pDiff);

    // Bernoulli volume flow u = gain * slit * sqrt(|p_m - p_mp|) * sgn(...)
    const uFlow = signP * slit * <f32>420.0 * Mathf.sqrt(absP + <f32>1e-6);
    const pMp = <f32>2.0 * pBack + lip.z0 * uFlow;

    // Force on lip reeds: pressure difference + collision restoring force when closed
    let force = (lip.pMouth - pMp) * <f32>0.018;
    if (yOpen < <f32>0.0) {
      // Nonlinear lip-collision cushion when upper/lower lips meet
      force -= yOpen * omega2 * <f32>3.5;
    }

    // Semi-implicit Euler integration
    const accel = force - damp * v - omega2 * y;
    v += accel * subDt;
    y += v * subDt;

    // Soft physical displacement clamp [-0.003, +0.003]
    if (y > <f32>0.003) { y = <f32>0.003; v *= <f32>-0.25; }
    if (y < <f32>-0.003) { y = <f32>-0.003; v *= <f32>-0.25; }

    pFwd = pMp - pBack;
    if (pFwd > <f32>2.5) pFwd = <f32>2.5;
    if (pFwd < <f32>-2.5) pFwd = <f32>-2.5;
  }

  lip.y = y;
  lip.v = v;
  return pFwd;
}
