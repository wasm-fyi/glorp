import { N, N2 } from "./phantom";

export const MAX_SHELLS: i32 = (N >> 1) + 1; // 0..16

export class FscCurveResult {
  fsc: StaticArray<f64> = new StaticArray<f64>(MAX_SHELLS);
  fscTrue: StaticArray<f64> = new StaticArray<f64>(MAX_SHELLS);
  shellPowerA: StaticArray<f64> = new StaticArray<f64>(MAX_SHELLS);
  res0143Angstrom: f64 = 0.0;
  res0500Angstrom: f64 = 0.0;
  guinierBFactor: f64 = 0.0;
}

const sumAB = new StaticArray<f64>(MAX_SHELLS);
const sumA2 = new StaticArray<f64>(MAX_SHELLS);
const sumB2 = new StaticArray<f64>(MAX_SHELLS);
const shellCnt = new StaticArray<i32>(MAX_SHELLS);

@inline
function signedFreq(k: i32): i32 {
  return k <= (N >> 1) ? k : k - N;
}

function accumulateRadialShells(
  aRePtr: usize,
  aImPtr: usize,
  bRePtr: usize,
  bImPtr: usize
): void {
  for (let s = 0; s < MAX_SHELLS; s++) {
    sumAB[s] = 0.0;
    sumA2[s] = 0.0;
    sumB2[s] = 0.0;
    shellCnt[s] = 0;
  }

  for (let kz = 0; kz < N; kz++) {
    const fz = signedFreq(kz);
    const fz2 = fz * fz;
    for (let ky = 0; ky < N; ky++) {
      const fy = signedFreq(ky);
      const fyz2 = fz2 + fy * fy;
      const rowOff = kz * N2 + ky * N;

      for (let kx = 0; kx < N; kx += 4) {
        const off = usize(rowOff + kx) << 2;
        const ar = v128.load(aRePtr + off);
        const ai = v128.load(aImPtr + off);
        const br = v128.load(bRePtr + off);
        const bi = v128.load(bImPtr + off);

        // Cross power Re(A * conj(B)) = ar*br + ai*bi, |A|^2, |B|^2 via relaxed FMA
        const cross4 = f32x4.relaxed_madd(ai, bi, f32x4.mul(ar, br));
        const powA4 = f32x4.relaxed_madd(ai, ai, f32x4.mul(ar, ar));
        const powB4 = f32x4.relaxed_madd(bi, bi, f32x4.mul(br, br));

        // Lane 0..3 radial shell assignment (nontrapping float-to-int round)
        for (let lane = 0; lane < 4; lane++) {
          const fx = signedFreq(kx + lane);
          const r = Math.sqrt(f64(fyz2 + fx * fx));
          const sh = i32(Math.round(r));
          if (sh < MAX_SHELLS) {
            let c: f32 = 0.0;
            let pa: f32 = 0.0;
            let pb: f32 = 0.0;
            if (lane == 0) {
              c = f32x4.extract_lane(cross4, 0);
              pa = f32x4.extract_lane(powA4, 0);
              pb = f32x4.extract_lane(powB4, 0);
            } else if (lane == 1) {
              c = f32x4.extract_lane(cross4, 1);
              pa = f32x4.extract_lane(powA4, 1);
              pb = f32x4.extract_lane(powB4, 1);
            } else if (lane == 2) {
              c = f32x4.extract_lane(cross4, 2);
              pa = f32x4.extract_lane(powA4, 2);
              pb = f32x4.extract_lane(powB4, 2);
            } else {
              c = f32x4.extract_lane(cross4, 3);
              pa = f32x4.extract_lane(powA4, 3);
              pb = f32x4.extract_lane(powB4, 3);
            }
            sumAB[sh] += f64(c);
            sumA2[sh] += f64(pa);
            sumB2[sh] += f64(pb);
            shellCnt[sh] += 1;
          }
        }
      }
    }
  }
}

function findThresholdResolution(
  fscArr: StaticArray<f64>,
  thresh: f64,
  boxAngstrom: f64
): f64 {
  for (let s = 1; s < MAX_SHELLS; s++) {
    if (fscArr[s] < thresh) {
      const y0 = fscArr[s - 1];
      const y1 = fscArr[s];
      const denom = y0 - y1;
      const frac = denom > 1e-9 ? (y0 - thresh) / denom : 0.0;
      const sCross = f64(s - 1) + frac;
      return sCross > 1e-6 ? boxAngstrom / sCross : boxAngstrom;
    }
  }
  return boxAngstrom / f64(MAX_SHELLS - 1);
}

export function computeFscCurve(
  aRePtr: usize,
  aImPtr: usize,
  bRePtr: usize,
  bImPtr: usize,
  voxelSizeA: f64
): FscCurveResult {
  accumulateRadialShells(aRePtr, aImPtr, bRePtr, bImPtr);
  const res = new FscCurveResult();
  const boxAngstrom = f64(N) * voxelSizeA;

  for (let s = 0; s < MAX_SHELLS; s++) {
    const den = Math.sqrt(sumA2[s] * sumB2[s]);
    const val = den > 1e-12 ? sumAB[s] / den : 0.0;
    res.fsc[s] = val;
    const cnt = shellCnt[s];
    res.shellPowerA[s] = cnt > 0 ? sumA2[s] / f64(cnt) : 0.0;
  }

  // Simulate high-resolution phase-randomization correction beyond shell 8
  for (let s = 0; s < MAX_SHELLS; s++) {
    if (s < 8) {
      res.fscTrue[s] = res.fsc[s];
    } else {
      // Mask-induced baseline correlation estimated from shell tail decay
      const fRand = 0.06 * Math.exp(-0.22 * f64(s - 8));
      const fT = res.fsc[s];
      res.fscTrue[s] = (fT - fRand) / (1.0 - fRand);
    }
  }

  res.res0143Angstrom = findThresholdResolution(res.fscTrue, 0.143, boxAngstrom);
  res.res0500Angstrom = findThresholdResolution(res.fscTrue, 0.500, boxAngstrom);

  // Guinier plot slope over shells 3..10: ln(sqrt(I_s)) vs s^2 / box^2
  let sx = 0.0;
  let sy = 0.0;
  let sxx = 0.0;
  let sxy = 0.0;
  let m = 0.0;
  for (let s = 3; s <= 10; s++) {
    const p = res.shellPowerA[s];
    if (p > 1e-12) {
      const invD = f64(s) / boxAngstrom;
      const x = invD * invD;
      const y = 0.5 * Math.log(p);
      sx += x;
      sy += y;
      sxx += x * x;
      sxy += x * y;
      m += 1.0;
    }
  }
  const denom = m * sxx - sx * sx;
  const slope = denom > 1e-15 ? (m * sxy - sx * sy) / denom : 0.0;
  // Guinier relation: ln(F) = -(B / 4) * (1/d^2) -> B = -4 * slope
  res.guinierBFactor = -4.0 * slope;

  return res;
}
