import { integrateQuatExp, dot3 } from "./math3d";
import { gjkClosestPoints, GJK_RESULT } from "./gjk";

// Motion state layout (64 bytes per body):
// [0..16):  pos0 (x, y, z, 0)
// [16..32): quat0 (x, y, z, w)
// [32..48): linVel (vx, vy, vz, 0)
// [48..64): angVel (wx, wy, wz, 0)
export const MOTION_STRIDE: i32 = 64;

// Output TOI struct (48 bytes):
// [0]:  toi (f32 in [0, 1], 1.0 if no hit)
// [4]:  hit (i32: 1 if hit, 0 if miss)
// [8]:  caIters (i32)
// [12]: gjkCalls (i32)
// [16..32): contactNormal (nx, ny, nz, 0)
// [32..48): contactPointA (px, py, pz, 0)
export const TOI_RESULT: usize = memory.data(48);

const POS_A_T: usize = memory.data(16);
const POS_B_T: usize = memory.data(16);
const QUAT_A_T: usize = memory.data(16);
const QUAT_B_T: usize = memory.data(16);

// Conservative Advancement swept-TOI solver (Mirtich 1996 / Bullet btContinuousConvexCollision).
// Advances t monotonically from 0 toward 1 using upper-bound closing velocity:
//   v_bound = dot(vA - vB, n_AB) + |omegaA| * rMaxA + |omegaB| * rMaxB
// Returns 1 if collision occurs in [0, 1], 0 otherwise.
export function conservativeAdvancementTOI(
  hullA: usize, motA: usize,
  hullB: usize, motB: usize,
  dtStep: f32,
  maxAllowedToi: f32
): i32 {
  const rMaxA = load<f32>(hullA + 4);
  const rMaxB = load<f32>(hullB + 4);

  const posA0 = v128.load(motA);
  const velA  = v128.load(motA + 32);
  const posB0 = v128.load(motB);
  const velB  = v128.load(motB + 32);

  const vAx = load<f32>(motA + 32); const vAy = load<f32>(motA + 36); const vAz = load<f32>(motA + 40);
  const wAx = load<f32>(motA + 48); const wAy = load<f32>(motA + 52); const wAz = load<f32>(motA + 56);
  const vBx = load<f32>(motB + 32); const vBy = load<f32>(motB + 36); const vBz = load<f32>(motB + 40);
  const wBx = load<f32>(motB + 48); const wBy = load<f32>(motB + 52); const wBz = load<f32>(motB + 56);

  const angSpeedBound = Mathf.sqrt(wAx * wAx + wAy * wAy + wAz * wAz) * rMaxA +
                        Mathf.sqrt(wBx * wBx + wBy * wBy + wBz * wBz) * rMaxB;

  const relVx = (vAx - vBx) * dtStep;
  const relVy = (vAy - vBy) * dtStep;
  const relVz = (vAz - vBz) * dtStep;
  const angBoundStep = angSpeedBound * dtStep;

  const targetDist: f32 = 0.0005;
  const tolerance: f32 = 0.0015;

  let lambda: f32 = 0.0;
  let caIter: i32 = 0;
  let totalGjk: i32 = 0;
  const maxCaIter: i32 = 48;

  for (caIter = 0; caIter < maxCaIter; caIter++) {
    const tReal = lambda * dtStep;
    const tVec = f32x4.splat(tReal);

    v128.store(POS_A_T, f32x4.add(posA0, f32x4.mul(velA, tVec)));
    v128.store(POS_B_T, f32x4.add(posB0, f32x4.mul(velB, tVec)));
    integrateQuatExp(motA + 16, wAx, wAy, wAz, tReal, QUAT_A_T);
    integrateQuatExp(motB + 16, wBx, wBy, wBz, tReal, QUAT_B_T);

    const dist = gjkClosestPoints(hullA, POS_A_T, QUAT_A_T, hullB, POS_B_T, QUAT_B_T);
    totalGjk += load<i32>(GJK_RESULT + 52);

    const nx = load<f32>(GJK_RESULT + 32);
    const ny = load<f32>(GJK_RESULT + 36);
    const nz = load<f32>(GJK_RESULT + 40);

    if (dist <= tolerance) {
      store<f32>(TOI_RESULT, lambda);
      store<i32>(TOI_RESULT + 4, 1);
      store<i32>(TOI_RESULT + 8, caIter + 1);
      store<i32>(TOI_RESULT + 12, totalGjk);
      v128.store(TOI_RESULT + 16, v128.load(GJK_RESULT + 32));
      v128.store(TOI_RESULT + 32, v128.load(GJK_RESULT));
      return 1;
    }

    // Upper bound on rate at which distance decreases per unit lambda in [0, 1]
    const linClosing = dot3(relVx, relVy, relVz, nx, ny, nz);
    const maxClosing = linClosing + angBoundStep;
    if (maxClosing <= 1e-6) {
      // Strictly separating or stationary: cannot collide in remainder of step
      break;
    }

    let dLambda = (dist - targetDist) / maxClosing;
    if (dLambda < 1e-5) dLambda = 1e-5;
    lambda += dLambda;
    if (lambda > maxAllowedToi) {
      break;
    }
  }

  store<f32>(TOI_RESULT, 1.0);
  store<i32>(TOI_RESULT + 4, 0);
  store<i32>(TOI_RESULT + 8, caIter);
  store<i32>(TOI_RESULT + 12, totalGjk);
  store<f32>(TOI_RESULT + 16, 0.0);
  store<f32>(TOI_RESULT + 20, 1.0);
  store<f32>(TOI_RESULT + 24, 0.0);
  store<f32>(TOI_RESULT + 28, 0.0);
  v128.store(TOI_RESULT + 32, posA0);
  return 0;
}
