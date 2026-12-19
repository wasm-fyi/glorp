import "./abort";
import { initChebyshevMatrices } from "./chebyshev";
import { J2_EARTH, MU_EARTH, OrbitState, propagateSegmentMCPI } from "./orbit";

@inline
function fnvMix(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function quantizeF64(val: f64, scale: f64): u64 {
  let s = val * scale;
  if (s > 9.0e15) s = 9.0e15;
  if (s < -9.0e15) s = -9.0e15;
  const r = <i64>Math.round(s);
  return <u64>r;
}

function runOrbitArc(
  state: OrbitState,
  segDt: f64,
  numSegments: i32,
  j2Coeff: f64,
  seed: u64
): u64 {
  const e0 = state.specificEnergy(j2Coeff);
  const hz0 = state.axialAngularMomentum();
  const h0 = state.angularMomentumNorm();

  let digest = seed;
  let totalIters: i32 = 0;

  for (let seg: i32 = 0; seg < numSegments; seg++) {
    const iters = propagateSegmentMCPI(state, segDt, j2Coeff, 32, 1e-12);
    totalIters += iters;

    const e = state.specificEnergy(j2Coeff);
    const hz = state.axialAngularMomentum();

    // Axisymmetric J2 conservation invariants: specific energy and axial angular momentum h_z
    if (Math.abs(e - e0) > 1e-8) return 0xDEAD0001;
    if (Math.abs(hz - hz0) > 1e-7) return 0xDEAD0002;
    if (j2Coeff == 0.0) {
      if (Math.abs(state.angularMomentumNorm() - h0) > 1e-7) return 0xDEAD0003;
    }

    digest = fnvMix(digest, quantizeF64(state.rx, 1e6));
    digest = fnvMix(digest, quantizeF64(state.ry, 1e6));
    digest = fnvMix(digest, quantizeF64(state.rz, 1e6));
    digest = fnvMix(digest, quantizeF64(state.vx, 1e8));
    digest = fnvMix(digest, quantizeF64(state.vy, 1e8));
    digest = fnvMix(digest, quantizeF64(state.vz, 1e8));
  }

  digest = fnvMix(digest, <u64>totalIters);
  return digest;
}

export function benchmark(): u64 {
  initChebyshevMatrices();

  let h: u64 = 14695981039346656037;

  // 1. Pure 2-body inclined elliptical orbit verification (36 segments x 400 s = 14400 s)
  const rPeri = 6878.137; // 500 km altitude perigee
  const vPeri = Math.sqrt(MU_EARTH / rPeri) * 1.12;
  const inc1 = 0.65;
  const orb1 = new OrbitState(
    rPeri,
    0.0,
    0.0,
    0.0,
    vPeri * Math.cos(inc1),
    vPeri * Math.sin(inc1)
  );
  h = runOrbitArc(orb1, 400.0, 36, 0.0, h);
  if ((h >> 16) == 0xDEAD) return h;

  // 2. J2-perturbed Sun-Synchronous LEO arc (48 segments x 300 s = 14400 s ~ 2.5 orbits)
  const rLeo = 7078.137;
  const vLeo = Math.sqrt(MU_EARTH / rLeo);
  const incSso = 1.710422667; // 98 deg retrograde inclination
  const orb2 = new OrbitState(
    rLeo,
    0.0,
    0.0,
    0.0,
    vLeo * Math.cos(incSso),
    vLeo * Math.sin(incSso)
  );
  h = runOrbitArc(orb2, 300.0, 48, J2_EARTH, h);
  if ((h >> 16) == 0xDEAD) return h;

  // 3. J2-perturbed eccentric Molniya transfer arc (40 segments x 450 s = 18000 s)
  const rMol = 7200.0;
  const vMol = Math.sqrt(MU_EARTH / rMol) * 1.28;
  const incMol = 1.1071487; // 63.4 deg critical inclination
  const orb3 = new OrbitState(
    rMol * 0.8,
    rMol * 0.6,
    0.0,
    -0.6 * vMol * Math.cos(incMol),
    0.8 * vMol * Math.cos(incMol),
    vMol * Math.sin(incMol)
  );
  h = runOrbitArc(orb3, 450.0, 40, J2_EARTH, h);

  return h;
}
