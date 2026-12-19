import { computeMoments, normCdfInv } from "./stats";
import { computeComponentVar, cornishFisherZ, evaluatePortfolioRisk } from "./cornish_fisher";

const T_OBS: i32 = 504;
const N_ASSETS: i32 = 12;

const RETURNS_PTR = memory.data(T_OBS * N_ASSETS * 8);
const WEIGHTS_PTR = memory.data(N_ASSETS * 8);
const MEANS_PTR   = memory.data(N_ASSETS * 8);
const COV_PTR     = memory.data(N_ASSETS * N_ASSETS * 8);
const PORT_PTR    = memory.data(T_OBS * 8);
const MOMENTS_PTR = memory.data(4 * 8);
const RISK_PTR    = memory.data(4 * 8);
const COMPVAR_PTR = memory.data(N_ASSETS * 8);

@inline
function splitmix64(state: u64): u64 {
  state += 0x9e3779b97f4a7c15;
  let z = state;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function fnv1a64u64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

@inline
function q64(v: f64): u64 {
  const scaled = v * 1e7;
  return <u64>(<i64>scaled);
}

function verifyIdentities(): bool {
  // 1. Gaussian limit: when skew=0 and kurt=0, z_CF == z
  const z99 = normCdfInv(0.01);
  const zcf0 = cornishFisherZ(z99, 0.0, 0.0);
  if (Math.abs(zcf0 - z99) > 1e-12) return false;
  if (Math.abs(z99 + 2.326347874) > 1e-6) return false;

  // 2. Negative skew (-0.8) and positive excess kurtosis (+3.5) must amplify left-tail 99% VaR
  const zcfFat = cornishFisherZ(z99, -0.8, 3.5);
  if (!(zcfFat < z99)) return false;

  return true;
}

function synthesizeSkewedPanel(seed: u64, crisisIntensity: f64): void {
  let rng: u64 = seed;

  for (let t: i32 = 0; t < T_OBS; t++) {
    // Draw common market factor + idiosyncratic terms with asymmetric negative jump tail
    rng = splitmix64(rng);
    const u1 = (<f64>(rng >> 11) + 0.5) / 9007199254740992.0;
    rng = splitmix64(rng);
    const u2 = (<f64>(rng >> 11) + 0.5) / 9007199254740992.0;
    const zMkt = Math.sqrt(-2.0 * Math.log(u1)) * Math.cos(6.283185307179586 * u2);

    // Occasional left-tail crash jump (approx 4% frequency)
    rng = splitmix64(rng);
    const uJump = (<f64>(rng >> 11)) / 9007199254740992.0;
    const jump = uJump < 0.04 ? -0.028 * crisisIntensity * (1.0 + uJump * 18.0) : 0.0;

    for (let i: i32 = 0; i < N_ASSETS; i++) {
      rng = splitmix64(rng);
      const a1 = (<f64>(rng >> 11) + 0.5) / 9007199254740992.0;
      rng = splitmix64(rng);
      const a2 = (<f64>(rng >> 11) + 0.5) / 9007199254740992.0;
      const zIdio = Math.sqrt(-2.0 * Math.log(a1)) * Math.cos(6.283185307179586 * a2);

      const beta = 0.45 + 0.08 * <f64>i;
      const sigmaIdio = 0.0065 + 0.0008 * <f64>(i & 3);
      const drift = 0.00025 + 0.00004 * <f64>i;
      const r = drift + beta * (0.0095 * zMkt + jump) + sigmaIdio * zIdio;
      store<f64>(RETURNS_PTR + (<usize>(t * N_ASSETS + i) << 3), r);
    }
  }
}

@inline
function getAlpha(idx: i32): f64 {
  if (idx == 0) return 0.05;
  if (idx == 1) return 0.025;
  if (idx == 2) return 0.01;
  return 0.005;
}

@inline
function getHorizon(idx: i32): i32 {
  if (idx == 0) return 1;
  if (idx == 1) return 5;
  return 10;
}

export function benchmark(): u64 {
  if (!verifyIdentities()) return 0xDEAD0001;

  let checksum: u64 = 14695981039346656037;
  const notional: f64 = 10_000_000.0; // $10M portfolio

  for (let regime: i32 = 0; regime < 4; regime++) {
    const intensity = 0.7 + 0.45 * <f64>regime;
    synthesizeSkewedPanel(0xCAFE_BEEF_1234_0001 + <u64>regime * 997, intensity);

    // Build normalized portfolio weights tilted by regime
    let wSum: f64 = 0.0;
    for (let i: i32 = 0; i < N_ASSETS; i++) {
      const wRaw = 1.0 + 0.25 * <f64>((i + regime) % 5);
      store<f64>(WEIGHTS_PTR + (<usize>i << 3), wRaw);
      wSum += wRaw;
    }
    for (let i: i32 = 0; i < N_ASSETS; i++) {
      const ptr = WEIGHTS_PTR + (<usize>i << 3);
      store<f64>(ptr, load<f64>(ptr) / wSum);
    }

    computeMoments(
      RETURNS_PTR,
      WEIGHTS_PTR,
      MEANS_PTR,
      COV_PTR,
      PORT_PTR,
      MOMENTS_PTR,
      T_OBS,
      N_ASSETS
    );

    const mean1d = load<f64>(MOMENTS_PTR);
    const std1d  = load<f64>(MOMENTS_PTR + 8);
    const skew1d = load<f64>(MOMENTS_PTR + 16);
    const kurt1d = load<f64>(MOMENTS_PTR + 24);

    checksum = fnv1a64u64(checksum, q64(mean1d * 1e4));
    checksum = fnv1a64u64(checksum, q64(std1d * 1e4));
    checksum = fnv1a64u64(checksum, q64(skew1d));
    checksum = fnv1a64u64(checksum, q64(kurt1d));

    for (let hi: i32 = 0; hi < 3; hi++) {
      const H = getHorizon(hi);
      for (let ai: i32 = 0; ai < 4; ai++) {
        const alpha = getAlpha(ai);
        evaluatePortfolioRisk(mean1d, std1d, skew1d, kurt1d, alpha, H, notional, RISK_PTR);

        const gVar  = load<f64>(RISK_PTR);
        const cfVar = load<f64>(RISK_PTR + 8);
        const mEs   = load<f64>(RISK_PTR + 16);
        const zCf   = load<f64>(RISK_PTR + 24);

        checksum = fnv1a64u64(checksum, q64(gVar));
        checksum = fnv1a64u64(checksum, q64(cfVar));
        checksum = fnv1a64u64(checksum, q64(mEs));

        if (H == 1 && ai == 2) {
          const sumComp = computeComponentVar(
            COV_PTR,
            WEIGHTS_PTR,
            COMPVAR_PTR,
            N_ASSETS,
            std1d,
            zCf,
            notional
          );
          checksum = fnv1a64u64(checksum, q64(sumComp));
          for (let i: i32 = 0; i < N_ASSETS; i++) {
            checksum = fnv1a64u64(checksum, q64(load<f64>(COMPVAR_PTR + (<usize>i << 3))));
          }
        }
      }
    }
  }

  return checksum;
}
