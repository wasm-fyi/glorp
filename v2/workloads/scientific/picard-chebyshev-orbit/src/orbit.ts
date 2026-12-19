import {
  NODES,
  NODES_PAD,
  coeffsToNodes,
  integrateChebyshevPicard,
  nodesToCoeffs,
} from "./chebyshev";

// Earth WGS-84 / EGM96 constants (km, s)
export const MU_EARTH: f64 = 398600.4418;
export const R_EARTH: f64 = 6378.137;
export const J2_EARTH: f64 = 1.08262668e-3;

// 6 state components: rx, ry, rz, vx, vy, vz, each with NODES_PAD f64 slots
export const STATE_STRIDE: i32 = NODES_PAD * 8;
export const POS_NODES_BUF: usize = memory.data(3 * STATE_STRIDE);
export const VEL_NODES_BUF: usize = memory.data(3 * STATE_STRIDE);
export const ACC_NODES_BUF: usize = memory.data(3 * STATE_STRIDE);
export const GAMMA_BUF: usize = memory.data(NODES_PAD * 8);
export const BETA_BUF: usize = memory.data(NODES_PAD * 8);

@inline
function posBuf(axis: i32): usize {
  return POS_NODES_BUF + <usize>(axis * STATE_STRIDE);
}

@inline
function velBuf(axis: i32): usize {
  return VEL_NODES_BUF + <usize>(axis * STATE_STRIDE);
}

@inline
function accBuf(axis: i32): usize {
  return ACC_NODES_BUF + <usize>(axis * STATE_STRIDE);
}

// Compute 2-body + J2 gravitational acceleration at all CGL nodes using SIMD128 f64x2
// processing 2 nodes per iteration!
function evaluateGravityAtNodes(j2Coeff: f64): void {
  const px0 = posBuf(0);
  const py0 = posBuf(1);
  const pz0 = posBuf(2);
  const ax0 = accBuf(0);
  const ay0 = accBuf(1);
  const az0 = accBuf(2);

  const vMu = f64x2.splat(-MU_EARTH);
  const vJ2Factor = f64x2.splat(-1.5 * j2Coeff * MU_EARTH * R_EARTH * R_EARTH);
  const vOnes = f64x2.splat(1.0);
  const vThree = f64x2.splat(3.0);
  const vFive = f64x2.splat(5.0);

  for (let j: i32 = 0; j < NODES_PAD; j += 2) {
    const off = <usize>(j * 8);
    const x = v128.load(px0 + off);
    const y = v128.load(py0 + off);
    const z = v128.load(pz0 + off);

    const r2 = f64x2.add(f64x2.add(f64x2.mul(x, x), f64x2.mul(y, y)), f64x2.mul(z, z));
    // Guard padded lane 33 (which may be zero) cleanly using max(r2, 1.0)
    const r2Safe = f64x2.max(r2, vOnes);
    const r = f64x2.sqrt(r2Safe);
    const invR2 = f64x2.div(vOnes, r2Safe);
    const invR3 = f64x2.div(invR2, r);
    const invR5 = f64x2.mul(invR3, invR2);

    const c2b = f64x2.mul(vMu, invR3);
    const z2OverR2 = f64x2.mul(f64x2.mul(z, z), invR2);
    const fiveZ2 = f64x2.mul(vFive, z2OverR2);
    const j2Scale = f64x2.mul(vJ2Factor, invR5);

    const factorXY = f64x2.add(c2b, f64x2.mul(j2Scale, f64x2.sub(vOnes, fiveZ2)));
    const factorZ = f64x2.add(c2b, f64x2.mul(j2Scale, f64x2.sub(vThree, fiveZ2)));

    v128.store(ax0 + off, f64x2.mul(factorXY, x));
    v128.store(ay0 + off, f64x2.mul(factorXY, y));
    v128.store(az0 + off, f64x2.mul(factorZ, z));
  }
}

export class OrbitState {
  rx: f64;
  ry: f64;
  rz: f64;
  vx: f64;
  vy: f64;
  vz: f64;

  constructor(rx: f64, ry: f64, rz: f64, vx: f64, vy: f64, vz: f64) {
    this.rx = rx;
    this.ry = ry;
    this.rz = rz;
    this.vx = vx;
    this.vy = vy;
    this.vz = vz;
  }

  specificEnergy(j2Coeff: f64): f64 {
    const r2 = this.rx * this.rx + this.ry * this.ry + this.rz * this.rz;
    const r = Math.sqrt(r2);
    const v2 = this.vx * this.vx + this.vy * this.vy + this.vz * this.vz;
    const ke = 0.5 * v2;
    const pe2b = -MU_EARTH / r;
    const z2r2 = (this.rz * this.rz) / r2;
    const peJ2 = (0.5 * j2Coeff * MU_EARTH * R_EARTH * R_EARTH / (r2 * r)) * (3.0 * z2r2 - 1.0);
    return ke + pe2b + peJ2;
  }

  axialAngularMomentum(): f64 {
    return this.rx * this.vy - this.ry * this.vx;
  }

  angularMomentumNorm(): f64 {
    const hx = this.ry * this.vz - this.rz * this.vy;
    const hy = this.rz * this.vx - this.rx * this.vz;
    const hz = this.rx * this.vy - this.ry * this.vx;
    return Math.sqrt(hx * hx + hy * hy + hz * hz);
  }
}

// Propagate one orbital segment [0, dt] using Modified Chebyshev-Picard Iteration (MCPI)
// Returns number of Picard iterations taken to converge below `tol`.
export function propagateSegmentMCPI(
  state: OrbitState,
  dt: f64,
  j2Coeff: f64,
  maxIters: i32,
  tol: f64
): i32 {
  const omega2 = 0.5 * dt;

  // Constant initial guess across all CGL nodes: r(tau) = r0, v(tau) = v0
  const r0 = [state.rx, state.ry, state.rz];
  const v0 = [state.vx, state.vy, state.vz];
  for (let axis: i32 = 0; axis < 3; axis++) {
    const pb = posBuf(axis);
    const vb = velBuf(axis);
    const rv = r0[axis];
    const vv = v0[axis];
    for (let j: i32 = 0; j < NODES_PAD; j++) {
      store<f64>(pb + <usize>(j * 8), rv);
      store<f64>(vb + <usize>(j * 8), vv);
    }
  }

  let iters: i32 = 0;
  for (let iter: i32 = 0; iter < maxIters; iter++) {
    iters = iter + 1;
    evaluateGravityAtNodes(j2Coeff);

    let maxDelta: f64 = 0.0;

    // Velocity Picard update: v^{(m+1)}(tau) = v0 + int_{-1}^{tau} omega2 * a(r^{(m)}) d tau'
    for (let axis: i32 = 0; axis < 3; axis++) {
      const vb = velBuf(axis);
      const ab = accBuf(axis);
      const prevEnd = load<f64>(vb + <usize>((NODES - 1) * 8));

      nodesToCoeffs(ab, GAMMA_BUF);
      integrateChebyshevPicard(GAMMA_BUF, BETA_BUF, v0[axis], omega2);
      coeffsToNodes(BETA_BUF, vb);

      const newEnd = load<f64>(vb + <usize>((NODES - 1) * 8));
      const diff = Math.abs(newEnd - prevEnd);
      if (diff > maxDelta) maxDelta = diff;
    }

    // Position Picard update (Gauss-Seidel): r^{(m+1)}(tau) = r0 + int_{-1}^{tau} omega2 * v^{(m+1)} d tau'
    for (let axis: i32 = 0; axis < 3; axis++) {
      const pb = posBuf(axis);
      const vb = velBuf(axis);
      const prevEnd = load<f64>(pb + <usize>((NODES - 1) * 8));

      nodesToCoeffs(vb, GAMMA_BUF);
      integrateChebyshevPicard(GAMMA_BUF, BETA_BUF, r0[axis], omega2);
      coeffsToNodes(BETA_BUF, pb);

      const newEnd = load<f64>(pb + <usize>((NODES - 1) * 8));
      const diff = Math.abs(newEnd - prevEnd);
      if (diff > maxDelta) maxDelta = diff;
    }

    if (iter >= 3 && maxDelta < tol) {
      break;
    }
  }

  // Extract final state at tau = +1 (CGL node index NODES - 1)
  const endOff = <usize>((NODES - 1) * 8);
  state.rx = load<f64>(posBuf(0) + endOff);
  state.ry = load<f64>(posBuf(1) + endOff);
  state.rz = load<f64>(posBuf(2) + endOff);
  state.vx = load<f64>(velBuf(0) + endOff);
  state.vy = load<f64>(velBuf(1) + endOff);
  state.vz = load<f64>(velBuf(2) + endOff);

  return iters;
}
