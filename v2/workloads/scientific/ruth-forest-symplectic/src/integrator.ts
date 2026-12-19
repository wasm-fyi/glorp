// Fourth-order Forest-Ruth (1990) canonical symplectic integrator in SIMD128 (f64x2)

// theta = 1 / (2 - 2^(1/3))
export const FR_THETA: f64 = 1.3512071919596577718;
export const FR_C1: f64 = 0.5 * FR_THETA;
export const FR_C2: f64 = 0.5 * (1.0 - FR_THETA);
export const FR_D1: f64 = FR_THETA;
export const FR_D2: f64 = 1.0 - 2.0 * FR_THETA;

// ---------------------------------------------------------------------------
// System 1: Coupled FPU-beta anharmonic oscillator lattice (N = 64 modes)
// ---------------------------------------------------------------------------
export const N_OSC: i32 = 64;
export const OSC_Q_BUF: usize = memory.data(N_OSC * 8);
export const OSC_P_BUF: usize = memory.data(N_OSC * 8);
export const OSC_F_BUF: usize = memory.data(N_OSC * 8);

const K_COUPLE: f64 = 1.25;
const BETA_ANHARM: f64 = 0.45;
const OMEGA2_ONSITE: f64 = 0.64;
const LAMBDA_ONSITE: f64 = 0.30;

export function initOscillators(): void {
  for (let i: i32 = 0; i < N_OSC; i++) {
    const theta = (2.0 * 3.14159265358979323846 * <f64>i) / <f64>N_OSC;
    const q = 0.55 * Math.sin(theta) + 0.25 * Math.cos(3.0 * theta);
    const p = 0.35 * Math.cos(2.0 * theta) - 0.15 * Math.sin(5.0 * theta);
    store<f64>(OSC_Q_BUF + <usize>(i * 8), q);
    store<f64>(OSC_P_BUF + <usize>(i * 8), p);
  }
}

export function oscillatorHamiltonian(): f64 {
  let ke: f64 = 0.0;
  let pe: f64 = 0.0;
  for (let i: i32 = 0; i < N_OSC; i++) {
    const q = load<f64>(OSC_Q_BUF + <usize>(i * 8));
    const p = load<f64>(OSC_P_BUF + <usize>(i * 8));
    const qNext = load<f64>(OSC_Q_BUF + <usize>(((i + 1) & (N_OSC - 1)) * 8));
    const dq = qNext - q;
    const dq2 = dq * dq;
    const q2 = q * q;
    ke += 0.5 * p * p;
    pe += 0.5 * OMEGA2_ONSITE * q2 + 0.25 * LAMBDA_ONSITE * q2 * q2;
    pe += 0.5 * K_COUPLE * dq2 + 0.25 * BETA_ANHARM * dq2 * dq2;
  }
  return ke + pe;
}

@inline
function driftOscillators(dtStage: f64): void {
  const vDt = f64x2.splat(dtStage);
  for (let i: i32 = 0; i < N_OSC; i += 2) {
    const off = <usize>(i * 8);
    const vq = v128.load(OSC_Q_BUF + off);
    const vp = v128.load(OSC_P_BUF + off);
    v128.store(OSC_Q_BUF + off, f64x2.add(vq, f64x2.mul(vp, vDt)));
  }
}

function computeOscillatorForces(): void {
  for (let i: i32 = 0; i < N_OSC; i++) {
    const q = load<f64>(OSC_Q_BUF + <usize>(i * 8));
    const qPrev = load<f64>(OSC_Q_BUF + <usize>(((i - 1) & (N_OSC - 1)) * 8));
    const qNext = load<f64>(OSC_Q_BUF + <usize>(((i + 1) & (N_OSC - 1)) * 8));

    const dr = qNext - q;
    const dl = q - qPrev;
    const fRight = K_COUPLE * dr + BETA_ANHARM * dr * dr * dr;
    const fLeft = K_COUPLE * dl + BETA_ANHARM * dl * dl * dl;
    const fOnsite = -OMEGA2_ONSITE * q - LAMBDA_ONSITE * q * q * q;

    store<f64>(OSC_F_BUF + <usize>(i * 8), fRight - fLeft + fOnsite);
  }
}

@inline
function kickOscillators(dtStage: f64): void {
  computeOscillatorForces();
  const vDt = f64x2.splat(dtStage);
  for (let i: i32 = 0; i < N_OSC; i += 2) {
    const off = <usize>(i * 8);
    const vp = v128.load(OSC_P_BUF + off);
    const vf = v128.load(OSC_F_BUF + off);
    v128.store(OSC_P_BUF + off, f64x2.add(vp, f64x2.mul(vf, vDt)));
  }
}

export function stepForestRuthOscillators(dt: f64): void {
  driftOscillators(FR_C1 * dt);
  kickOscillators(FR_D1 * dt);
  driftOscillators(FR_C2 * dt);
  kickOscillators(FR_D2 * dt);
  driftOscillators(FR_C2 * dt);
  kickOscillators(FR_D1 * dt);
  driftOscillators(FR_C1 * dt);
}

// ---------------------------------------------------------------------------
// System 2: Resonant Planetary N-Body System (Sun + 4 resonant planets)
// Units: AU, years, solar masses => G = 4 * pi^2
// ---------------------------------------------------------------------------
export const N_BODIES: i32 = 5;
// State layout per body: 4 x f64 (x, y, z, pad) = 32 bytes = 2 v128 loads
export const BODY_POS_BUF: usize = memory.data(N_BODIES * 32);
export const BODY_VEL_BUF: usize = memory.data(N_BODIES * 32);
export const BODY_ACC_BUF: usize = memory.data(N_BODIES * 32);
export const BODY_MASS_BUF: usize = memory.data(N_BODIES * 8);

const G_AU: f64 = 39.478417604357434; // 4 * pi^2

@inline
function setBody(idx: i32, mass: f64, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64): void {
  const off = <usize>(idx * 32);
  store<f64>(BODY_MASS_BUF + <usize>(idx * 8), mass);
  v128.store(BODY_POS_BUF + off, f64x2(x, y));
  v128.store(BODY_POS_BUF + off + 16, f64x2(z, 0.0));
  v128.store(BODY_VEL_BUF + off, f64x2(vx, vy));
  v128.store(BODY_VEL_BUF + off + 16, f64x2(vz, 0.0));
}

export function initPlanetarySystem(): void {
  // Resonant outer giant system (5:2 near-resonance + Laplace-like inner chain)
  // Masses in solar masses
  const m0: f64 = 1.0;
  const m1: f64 = 3.2e-4;
  const m2: f64 = 9.54e-4; // Jupiter-like
  const m3: f64 = 2.86e-4; // Saturn-like near 5:2 resonance
  const m4: f64 = 5.15e-5; // Neptune-like

  const a1: f64 = 2.60;
  const a2: f64 = 5.20;
  const a3: f64 = 9.58;
  const a4: f64 = 15.20;

  const v1 = Math.sqrt(G_AU / a1) * 1.02;
  const v2 = Math.sqrt(G_AU / a2) * 0.985;
  const v3 = Math.sqrt(G_AU / a3) * 1.015;
  const v4 = Math.sqrt(G_AU / a4) * 0.99;

  setBody(0, m0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
  setBody(1, m1, a1, 0.0, 0.05, 0.0, v1 * 0.998, 0.06 * v1);
  setBody(2, m2, -0.5 * a2, 0.8660254 * a2, -0.08, -0.8660254 * v2, -0.5 * v2, 0.03 * v2);
  setBody(3, m3, 0.0, -a3, 0.14, v3, 0.0, -0.04 * v3);
  setBody(4, m4, 0.70710678 * a4, 0.70710678 * a4, -0.22, -0.70710678 * v4, 0.70710678 * v4, 0.05 * v4);

  // Shift to barycentric rest frame (zero total linear momentum)
  let mx: f64 = 0.0;
  let my: f64 = 0.0;
  let mz: f64 = 0.0;
  let totalM: f64 = 0.0;
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const mi = load<f64>(BODY_MASS_BUF + <usize>(i * 8));
    const off = <usize>(i * 32);
    totalM += mi;
    mx += mi * load<f64>(BODY_VEL_BUF + off);
    my += mi * load<f64>(BODY_VEL_BUF + off + 8);
    mz += mi * load<f64>(BODY_VEL_BUF + off + 16);
  }
  const vxB = mx / totalM;
  const vyB = my / totalM;
  const vzB = mz / totalM;
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const off = <usize>(i * 32);
    store<f64>(BODY_VEL_BUF + off, load<f64>(BODY_VEL_BUF + off) - vxB);
    store<f64>(BODY_VEL_BUF + off + 8, load<f64>(BODY_VEL_BUF + off + 8) - vyB);
    store<f64>(BODY_VEL_BUF + off + 16, load<f64>(BODY_VEL_BUF + off + 16) - vzB);
  }
}

@inline
function driftBodies(dtStage: f64): void {
  const vDt = f64x2.splat(dtStage);
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const off = <usize>(i * 32);
    const p0 = v128.load(BODY_POS_BUF + off);
    const p1 = v128.load(BODY_POS_BUF + off + 16);
    const v0 = v128.load(BODY_VEL_BUF + off);
    const v1 = v128.load(BODY_VEL_BUF + off + 16);
    v128.store(BODY_POS_BUF + off, f64x2.add(p0, f64x2.mul(v0, vDt)));
    v128.store(BODY_POS_BUF + off + 16, f64x2.add(p1, f64x2.mul(v1, vDt)));
  }
}

function computeBodyAccelerations(): void {
  memory.fill(BODY_ACC_BUF, 0, <usize>(N_BODIES * 32));

  for (let i: i32 = 0; i < N_BODIES; i++) {
    const mi = load<f64>(BODY_MASS_BUF + <usize>(i * 8));
    const offI = <usize>(i * 32);
    const xi0 = v128.load(BODY_POS_BUF + offI);
    const xi1 = v128.load(BODY_POS_BUF + offI + 16);

    for (let j: i32 = i + 1; j < N_BODIES; j++) {
      const mj = load<f64>(BODY_MASS_BUF + <usize>(j * 8));
      const offJ = <usize>(j * 32);
      const xj0 = v128.load(BODY_POS_BUF + offJ);
      const xj1 = v128.load(BODY_POS_BUF + offJ + 16);

      const d0 = f64x2.sub(xj0, xi0);
      const d1 = f64x2.sub(xj1, xi1);
      const d0sq = f64x2.mul(d0, d0);
      const d1sq = f64x2.mul(d1, d1);
      const r2 =
        f64x2.extract_lane(d0sq, 0) +
        f64x2.extract_lane(d0sq, 1) +
        f64x2.extract_lane(d1sq, 0);
      const r = Math.sqrt(r2);
      const gInvR3 = G_AU / (r2 * r);

      const sI = f64x2.splat(mj * gInvR3);
      const sJ = f64x2.splat(mi * gInvR3);

      v128.store(BODY_ACC_BUF + offI, f64x2.add(v128.load(BODY_ACC_BUF + offI), f64x2.mul(d0, sI)));
      v128.store(
        BODY_ACC_BUF + offI + 16,
        f64x2.add(v128.load(BODY_ACC_BUF + offI + 16), f64x2.mul(d1, sI))
      );

      v128.store(BODY_ACC_BUF + offJ, f64x2.sub(v128.load(BODY_ACC_BUF + offJ), f64x2.mul(d0, sJ)));
      v128.store(
        BODY_ACC_BUF + offJ + 16,
        f64x2.sub(v128.load(BODY_ACC_BUF + offJ + 16), f64x2.mul(d1, sJ))
      );
    }
  }
}

@inline
function kickBodies(dtStage: f64): void {
  computeBodyAccelerations();
  const vDt = f64x2.splat(dtStage);
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const off = <usize>(i * 32);
    const v0 = v128.load(BODY_VEL_BUF + off);
    const v1 = v128.load(BODY_VEL_BUF + off + 16);
    const a0 = v128.load(BODY_ACC_BUF + off);
    const a1 = v128.load(BODY_ACC_BUF + off + 16);
    v128.store(BODY_VEL_BUF + off, f64x2.add(v0, f64x2.mul(a0, vDt)));
    v128.store(BODY_VEL_BUF + off + 16, f64x2.add(v1, f64x2.mul(a1, vDt)));
  }
}

export function stepForestRuthBodies(dt: f64): void {
  driftBodies(FR_C1 * dt);
  kickBodies(FR_D1 * dt);
  driftBodies(FR_C2 * dt);
  kickBodies(FR_D2 * dt);
  driftBodies(FR_C2 * dt);
  kickBodies(FR_D1 * dt);
  driftBodies(FR_C1 * dt);
}

export function planetaryEnergy(): f64 {
  let ke: f64 = 0.0;
  let pe: f64 = 0.0;
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const mi = load<f64>(BODY_MASS_BUF + <usize>(i * 8));
    const offI = <usize>(i * 32);
    const vx = load<f64>(BODY_VEL_BUF + offI);
    const vy = load<f64>(BODY_VEL_BUF + offI + 8);
    const vz = load<f64>(BODY_VEL_BUF + offI + 16);
    ke += 0.5 * mi * (vx * vx + vy * vy + vz * vz);

    const xi = load<f64>(BODY_POS_BUF + offI);
    const yi = load<f64>(BODY_POS_BUF + offI + 8);
    const zi = load<f64>(BODY_POS_BUF + offI + 16);
    for (let j: i32 = i + 1; j < N_BODIES; j++) {
      const mj = load<f64>(BODY_MASS_BUF + <usize>(j * 8));
      const offJ = <usize>(j * 32);
      const dx = load<f64>(BODY_POS_BUF + offJ) - xi;
      const dy = load<f64>(BODY_POS_BUF + offJ + 8) - yi;
      const dz = load<f64>(BODY_POS_BUF + offJ + 16) - zi;
      const r = Math.sqrt(dx * dx + dy * dy + dz * dz);
      pe -= (G_AU * mi * mj) / r;
    }
  }
  return ke + pe;
}

export function planetaryAngularMomentumNorm(): f64 {
  let lx: f64 = 0.0;
  let ly: f64 = 0.0;
  let lz: f64 = 0.0;
  for (let i: i32 = 0; i < N_BODIES; i++) {
    const mi = load<f64>(BODY_MASS_BUF + <usize>(i * 8));
    const off = <usize>(i * 32);
    const x = load<f64>(BODY_POS_BUF + off);
    const y = load<f64>(BODY_POS_BUF + off + 8);
    const z = load<f64>(BODY_POS_BUF + off + 16);
    const vx = load<f64>(BODY_VEL_BUF + off);
    const vy = load<f64>(BODY_VEL_BUF + off + 8);
    const vz = load<f64>(BODY_VEL_BUF + off + 16);
    lx += mi * (y * vz - z * vy);
    ly += mi * (z * vx - x * vz);
    lz += mi * (x * vy - y * vx);
  }
  return Math.sqrt(lx * lx + ly * ly + lz * lz);
}

// Compute Keplerian semi-major axis a and eccentricity e of planet `idx` relative to Sun (body 0)
export function planetKeplerAandE(idx: i32): f64 {
  const off0 = <usize>0;
  const off = <usize>(idx * 32);
  const mu = G_AU * (load<f64>(BODY_MASS_BUF) + load<f64>(BODY_MASS_BUF + <usize>(idx * 8)));

  const rx = load<f64>(BODY_POS_BUF + off) - load<f64>(BODY_POS_BUF + off0);
  const ry = load<f64>(BODY_POS_BUF + off + 8) - load<f64>(BODY_POS_BUF + off0 + 8);
  const rz = load<f64>(BODY_POS_BUF + off + 16) - load<f64>(BODY_POS_BUF + off0 + 16);

  const vx = load<f64>(BODY_VEL_BUF + off) - load<f64>(BODY_VEL_BUF + off0);
  const vy = load<f64>(BODY_VEL_BUF + off + 8) - load<f64>(BODY_VEL_BUF + off0 + 8);
  const vz = load<f64>(BODY_VEL_BUF + off + 16) - load<f64>(BODY_VEL_BUF + off0 + 16);

  const r = Math.sqrt(rx * rx + ry * ry + rz * rz);
  const v2 = vx * vx + vy * vy + vz * vz;
  const invA = 2.0 / r - v2 / mu;
  const a = 1.0 / invA;
  const hx = ry * vz - rz * vy;
  const hy = rz * vx - rx * vz;
  const hz = rx * vy - ry * vx;
  const h2 = hx * hx + hy * hy + hz * hz;
  const e2 = Math.max(0.0, 1.0 - h2 * invA / mu);
  return a + 100.0 * Math.sqrt(e2);
}
