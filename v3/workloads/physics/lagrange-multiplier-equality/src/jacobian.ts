import {
  ADJ_DEG_PTR,
  ADJ_LIST_PTR,
  BAND_PTR,
  BFS_QUEUE_PTR,
  BFS_VISITED_PTR,
  COL_OFF_PTR,
  COL_TOP_PTR,
  DIAG_PTR,
  J_BODY_A_PTR,
  J_BODY_B_PTR,
  J_VALS_PTR,
  JOINT_PTR,
  JOINT_STRIDE_BYTES,
  MAX_BAND_ENTRIES,
  MAX_ROWS,
  PHI_ERR_PTR,
  RHS_PTR,
  ROW_INV_PERM_PTR,
  ROW_PERM_PTR,
  bodyF64,
  setBodyF64,
  simdDot6,
} from "./arena";
import { JOINT_BALL3, JOINT_DIST, JOINT_HINGE5, gCounts } from "./scene";

const ROT_TMP: usize = memory.data(9 * 8);
const R_MAT_A: usize = memory.data(9 * 8);
const R_MAT_B: usize = memory.data(9 * 8);

function quatToMat3(b: i32, outPtr: usize): void {
  const x = bodyF64(b, 3);
  const y = bodyF64(b, 4);
  const z = bodyF64(b, 5);
  const w = bodyF64(b, 6);
  const xx = x * x;
  const yy = y * y;
  const zz = z * z;
  const xy = x * y;
  const xz = x * z;
  const yz = y * z;
  const wx = w * x;
  const wy = w * y;
  const wz = w * z;

  store<f64>(outPtr + 0, 1.0 - 2.0 * (yy + zz));
  store<f64>(outPtr + 8, 2.0 * (xy - wz));
  store<f64>(outPtr + 16, 2.0 * (xz + wy));
  store<f64>(outPtr + 24, 2.0 * (xy + wz));
  store<f64>(outPtr + 32, 1.0 - 2.0 * (xx + zz));
  store<f64>(outPtr + 40, 2.0 * (yz - wx));
  store<f64>(outPtr + 48, 2.0 * (xz - wy));
  store<f64>(outPtr + 56, 2.0 * (yz + wx));
  store<f64>(outPtr + 64, 1.0 - 2.0 * (xx + yy));
}

export function updateWorldInertia(): void {
  const nb = gCounts.bodies;
  for (let b: i32 = 0; b < nb; b++) {
    const invM = bodyF64(b, 13);
    if (invM == 0.0) continue;
    quatToMat3(b, ROT_TMP);
    const i0 = bodyF64(b, 14);
    const i1 = bodyF64(b, 15);
    const i2 = bodyF64(b, 16);
    for (let r: i32 = 0; r < 3; r++) {
      const r0 = load<f64>(ROT_TMP + <usize>((r * 3 + 0) << 3)) * i0;
      const r1 = load<f64>(ROT_TMP + <usize>((r * 3 + 1) << 3)) * i1;
      const r2 = load<f64>(ROT_TMP + <usize>((r * 3 + 2) << 3)) * i2;
      for (let c: i32 = 0; c < 3; c++) {
        const val =
          r0 * load<f64>(ROT_TMP + <usize>((c * 3 + 0) << 3)) +
          r1 * load<f64>(ROT_TMP + <usize>((c * 3 + 1) << 3)) +
          r2 * load<f64>(ROT_TMP + <usize>((c * 3 + 2) << 3));
        setBodyF64(b, 17 + r * 3 + c, val);
      }
    }
  }
}

@inline
function setJRow(
  row: i32,
  bodyA: i32,
  bodyB: i32,
  lax: f64,
  lay: f64,
  laz: f64,
  aax: f64,
  aay: f64,
  aaz: f64,
  lbx: f64,
  lby: f64,
  lbz: f64,
  abx: f64,
  aby: f64,
  abz: f64,
  phi: f64
): void {
  store<i32>(J_BODY_A_PTR + <usize>(row << 2), bodyA);
  store<i32>(J_BODY_B_PTR + <usize>(row << 2), bodyB);
  store<f64>(PHI_ERR_PTR + <usize>(row << 3), phi);
  const p = J_VALS_PTR + <usize>((row * 12) << 3);
  store<f64>(p + 0, lax);
  store<f64>(p + 8, lay);
  store<f64>(p + 16, laz);
  store<f64>(p + 24, aax);
  store<f64>(p + 32, aay);
  store<f64>(p + 40, aaz);
  store<f64>(p + 48, lbx);
  store<f64>(p + 56, lby);
  store<f64>(p + 64, lbz);
  store<f64>(p + 72, abx);
  store<f64>(p + 80, aby);
  store<f64>(p + 88, abz);
}

/**
 * Computes constraint Jacobian J and position violation Phi for all joints.
 */
export function buildConstraintJacobians(dt: f64): f64 {
  const nj = gCounts.joints;
  let maxAbsPhi: f64 = 0.0;

  for (let j: i32 = 0; j < nj; j++) {
    const jp = JOINT_PTR + <usize>(j * JOINT_STRIDE_BYTES);
    const bodyA = load<i32>(jp + 0);
    const bodyB = load<i32>(jp + 4);
    const jType = load<i32>(jp + 8);
    const r0 = load<i32>(jp + 12);

    quatToMat3(bodyA, R_MAT_A);
    quatToMat3(bodyB, R_MAT_B);

    const lax = load<f64>(jp + 24);
    const lay = load<f64>(jp + 32);
    const laz = load<f64>(jp + 40);
    const lbx = load<f64>(jp + 48);
    const lby = load<f64>(jp + 56);
    const lbz = load<f64>(jp + 64);

    // World anchor offsets rA = R_A * localA, rB = R_B * localB
    const rAx =
      load<f64>(R_MAT_A + 0) * lax +
      load<f64>(R_MAT_A + 8) * lay +
      load<f64>(R_MAT_A + 16) * laz;
    const rAy =
      load<f64>(R_MAT_A + 24) * lax +
      load<f64>(R_MAT_A + 32) * lay +
      load<f64>(R_MAT_A + 40) * laz;
    const rAz =
      load<f64>(R_MAT_A + 48) * lax +
      load<f64>(R_MAT_A + 56) * lay +
      load<f64>(R_MAT_A + 64) * laz;

    const rBx =
      load<f64>(R_MAT_B + 0) * lbx +
      load<f64>(R_MAT_B + 8) * lby +
      load<f64>(R_MAT_B + 16) * lbz;
    const rBy =
      load<f64>(R_MAT_B + 24) * lbx +
      load<f64>(R_MAT_B + 32) * lby +
      load<f64>(R_MAT_B + 40) * lbz;
    const rBz =
      load<f64>(R_MAT_B + 48) * lbx +
      load<f64>(R_MAT_B + 56) * lby +
      load<f64>(R_MAT_B + 64) * lbz;

    const pAx = bodyF64(bodyA, 0) + rAx;
    const pAy = bodyF64(bodyA, 1) + rAy;
    const pAz = bodyF64(bodyA, 2) + rAz;
    const pBx = bodyF64(bodyB, 0) + rBx;
    const pBy = bodyF64(bodyB, 1) + rBy;
    const pBz = bodyF64(bodyB, 2) + rBz;

    if (jType == JOINT_DIST) {
      const dx = pBx - pAx;
      const dy = pBy - pAy;
      const dz = pBz - pAz;
      const dist = Math.sqrt(dx * dx + dy * dy + dz * dz + 1e-16);
      const nx = dx / dist;
      const ny = dy / dist;
      const nz = dz / dist;
      const target = load<f64>(jp + 120);
      const phi = dist - target;
      if (Math.abs(phi) > maxAbsPhi) maxAbsPhi = Math.abs(phi);

      // J = [-n^T, -(rA x n)^T, n^T, (rB x n)^T]
      const cAx = rAy * nz - rAz * ny;
      const cAy = rAz * nx - rAx * nz;
      const cAz = rAx * ny - rAy * nx;
      const cBx = rBy * nz - rBz * ny;
      const cBy = rBz * nx - rBx * nz;
      const cBz = rBx * ny - rBy * nx;
      setJRow(r0, bodyA, bodyB, -nx, -ny, -nz, -cAx, -cAy, -cAz, nx, ny, nz, cBx, cBy, cBz, phi);
    } else {
      // 3-DOF ball-socket anchor coincidence: pB - pA = 0
      const ex = pBx - pAx;
      const ey = pBy - pAy;
      const ez = pBz - pAz;
      if (Math.abs(ex) > maxAbsPhi) maxAbsPhi = Math.abs(ex);
      if (Math.abs(ey) > maxAbsPhi) maxAbsPhi = Math.abs(ey);
      if (Math.abs(ez) > maxAbsPhi) maxAbsPhi = Math.abs(ez);

      // Row 0 (X): [-1,0,0, -(rA x ex), 1,0,0, (rB x ex)] => r x (1,0,0) = (0, rz, -ry)
      setJRow(r0 + 0, bodyA, bodyB, -1.0, 0.0, 0.0, 0.0, -rAz, rAy, 1.0, 0.0, 0.0, 0.0, rBz, -rBy, ex);
      // Row 1 (Y): r x (0,1,0) = (-rz, 0, rx)
      setJRow(r0 + 1, bodyA, bodyB, 0.0, -1.0, 0.0, rAz, 0.0, -rAx, 0.0, 1.0, 0.0, -rBz, 0.0, rBx, ey);
      // Row 2 (Z): r x (0,0,1) = (ry, -rx, 0)
      setJRow(r0 + 2, bodyA, bodyB, 0.0, 0.0, -1.0, -rAy, rAx, 0.0, 0.0, 0.0, 1.0, rBy, -rBx, 0.0, ez);

      if (jType == JOINT_HINGE5) {
        // Two angular alignment rows: hinge axisA (in world) orthogonal to two basis vectors of axisB
        const aax = load<f64>(jp + 72);
        const aay = load<f64>(jp + 80);
        const aaz = load<f64>(jp + 88);
        const hAx =
          load<f64>(R_MAT_A + 0) * aax +
          load<f64>(R_MAT_A + 8) * aay +
          load<f64>(R_MAT_A + 16) * aaz;
        const hAy =
          load<f64>(R_MAT_A + 24) * aax +
          load<f64>(R_MAT_A + 32) * aay +
          load<f64>(R_MAT_A + 40) * aaz;
        const hAz =
          load<f64>(R_MAT_A + 48) * aax +
          load<f64>(R_MAT_A + 56) * aay +
          load<f64>(R_MAT_A + 64) * aaz;

        const hBx = load<f64>(R_MAT_B + 16); // local Z of B
        const hBy = load<f64>(R_MAT_B + 40);
        const hBz = load<f64>(R_MAT_B + 64);

        // Two orthogonal axes u1, u2 from R_MAT_B cols 0 and 1
        const u1x = load<f64>(R_MAT_B + 0);
        const u1y = load<f64>(R_MAT_B + 24);
        const u1z = load<f64>(R_MAT_B + 48);
        const u2x = load<f64>(R_MAT_B + 8);
        const u2y = load<f64>(R_MAT_B + 32);
        const u2z = load<f64>(R_MAT_B + 56);

        // Angular constraint Phi = [hA . u1, hA . u2]
        const phi3 = hAx * u1x + hAy * u1y + hAz * u1z;
        const phi4 = hAx * u2x + hAy * u2y + hAz * u2z;
        if (Math.abs(phi3) > maxAbsPhi) maxAbsPhi = Math.abs(phi3);
        if (Math.abs(phi4) > maxAbsPhi) maxAbsPhi = Math.abs(phi4);

        // c1 = hA x u1, c2 = hA x u2
        const c1x = hAy * u1z - hAz * u1y;
        const c1y = hAz * u1x - hAx * u1z;
        const c1z = hAx * u1y - hAy * u1x;
        const c2x = hAy * u2z - hAz * u2y;
        const c2y = hAz * u2x - hAx * u2z;
        const c2z = hAx * u2y - hAy * u2x;
        const _keep = hBx + hBy + hBz;
        if (_keep > 1e9) setJRow(r0 + 3, bodyA, bodyB, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);

        setJRow(r0 + 3, bodyA, bodyB, 0.0, 0.0, 0.0, -c1x, -c1y, -c1z, 0.0, 0.0, 0.0, c1x, c1y, c1z, phi3);
        setJRow(r0 + 4, bodyA, bodyB, 0.0, 0.0, 0.0, -c2x, -c2y, -c2z, 0.0, 0.0, 0.0, c2x, c2y, c2z, phi4);
      }
    }
  }

  // Build RHS = -J * v_star - (erp / dt) * Phi
  const nr = gCounts.rows;
  const erp = 0.25 / dt;
  for (let r: i32 = 0; r < nr; r++) {
    const bA = load<i32>(J_BODY_A_PTR + <usize>(r << 2));
    const bB = load<i32>(J_BODY_B_PTR + <usize>(r << 2));
    const jp = J_VALS_PTR + <usize>((r * 12) << 3);

    const jvA =
      load<f64>(jp + 0) * bodyF64(bA, 7) +
      load<f64>(jp + 8) * bodyF64(bA, 8) +
      load<f64>(jp + 16) * bodyF64(bA, 9) +
      load<f64>(jp + 24) * bodyF64(bA, 10) +
      load<f64>(jp + 32) * bodyF64(bA, 11) +
      load<f64>(jp + 40) * bodyF64(bA, 12);
    const jvB =
      load<f64>(jp + 48) * bodyF64(bB, 7) +
      load<f64>(jp + 56) * bodyF64(bB, 8) +
      load<f64>(jp + 64) * bodyF64(bB, 9) +
      load<f64>(jp + 72) * bodyF64(bB, 10) +
      load<f64>(jp + 80) * bodyF64(bB, 11) +
      load<f64>(jp + 88) * bodyF64(bB, 12);

    const phi = load<f64>(PHI_ERR_PTR + <usize>(r << 3));
    store<f64>(RHS_PTR + <usize>(r << 3), -(jvA + jvB) - erp * phi);
  }

  return maxAbsPhi;
}

/**
 * Reverse Cuthill-McKee bandwidth-minimizing constraint row ordering + skyline assembly of J * M^-1 * J^T.
 */
export function assembleSparseSkylineSystem(): i32 {
  const n = gCounts.rows;
  memory.fill(ADJ_DEG_PTR, 0, <usize>(n << 2));
  memory.fill(BFS_VISITED_PTR, 0, <usize>(n << 2));

  // Build row-coupling adjacency graph (rows share a dynamic body)
  for (let i: i32 = 0; i < n; i++) {
    const iA = load<i32>(J_BODY_A_PTR + <usize>(i << 2));
    const iB = load<i32>(J_BODY_B_PTR + <usize>(i << 2));
    const mA = bodyF64(iA, 13) > 0.0;
    const mB = bodyF64(iB, 13) > 0.0;

    for (let j: i32 = i + 1; j < n; j++) {
      const jA = load<i32>(J_BODY_A_PTR + <usize>(j << 2));
      const jB = load<i32>(J_BODY_B_PTR + <usize>(j << 2));
      const share =
        (mA && (iA == jA || iA == jB)) || (mB && (iB == jA || iB == jB));
      if (share) {
        const dI = load<i32>(ADJ_DEG_PTR + <usize>(i << 2));
        const dJ = load<i32>(ADJ_DEG_PTR + <usize>(j << 2));
        if (dI < 32) {
          store<i32>(ADJ_LIST_PTR + <usize>(((i * 32 + dI) << 2)), j);
          store<i32>(ADJ_DEG_PTR + <usize>(i << 2), dI + 1);
        }
        if (dJ < 32) {
          store<i32>(ADJ_LIST_PTR + <usize>(((j * 32 + dJ) << 2)), i);
          store<i32>(ADJ_DEG_PTR + <usize>(j << 2), dJ + 1);
        }
      }
    }
  }

  // BFS / Cuthill-McKee traversal across all connected components
  let outPos: i32 = 0;
  for (let start: i32 = 0; start < n; start++) {
    if (load<i32>(BFS_VISITED_PTR + <usize>(start << 2)) != 0) continue;
    let qHead: i32 = 0;
    let qTail: i32 = 0;
    store<i32>(BFS_QUEUE_PTR, start);
    store<i32>(BFS_VISITED_PTR + <usize>(start << 2), 1);
    qTail = 1;

    while (qHead < qTail) {
      const u = load<i32>(BFS_QUEUE_PTR + <usize>(qHead << 2));
      qHead++;
      store<i32>(ROW_PERM_PTR + <usize>(outPos << 2), u);
      outPos++;

      const deg = load<i32>(ADJ_DEG_PTR + <usize>(u << 2));
      for (let k: i32 = 0; k < deg; k++) {
        const v = load<i32>(ADJ_LIST_PTR + <usize>(((u * 32 + k) << 2)));
        if (load<i32>(BFS_VISITED_PTR + <usize>(v << 2)) == 0) {
          store<i32>(BFS_VISITED_PTR + <usize>(v << 2), 1);
          store<i32>(BFS_QUEUE_PTR + <usize>(qTail << 2), v);
          qTail++;
        }
      }
    }
  }

  // Reverse into RCM ordering (perm[newIdx] = origRow)
  for (let i: i32 = 0; i < n / 2; i++) {
    const j = n - 1 - i;
    const a = load<i32>(ROW_PERM_PTR + <usize>(i << 2));
    const b = load<i32>(ROW_PERM_PTR + <usize>(j << 2));
    store<i32>(ROW_PERM_PTR + <usize>(i << 2), b);
    store<i32>(ROW_PERM_PTR + <usize>(j << 2), a);
  }
  for (let newIdx: i32 = 0; newIdx < n; newIdx++) {
    const orig = load<i32>(ROW_PERM_PTR + <usize>(newIdx << 2));
    store<i32>(ROW_INV_PERM_PTR + <usize>(orig << 2), newIdx);
  }

  // Compute skyline column heights colTop[j] = min(j, min coupled k < j)
  let totalBand: i32 = 0;
  for (let j: i32 = 0; j < n; j++) {
    const origJ = load<i32>(ROW_PERM_PTR + <usize>(j << 2));
    let top = j;
    const deg = load<i32>(ADJ_DEG_PTR + <usize>(origJ << 2));
    for (let e: i32 = 0; e < deg; e++) {
      const origK = load<i32>(ADJ_LIST_PTR + <usize>(((origJ * 32 + e) << 2)));
      const newK = load<i32>(ROW_INV_PERM_PTR + <usize>(origK << 2));
      if (newK < top) top = newK;
    }
    store<i32>(COL_TOP_PTR + <usize>(j << 2), top);
    store<i32>(COL_OFF_PTR + <usize>(j << 2), totalBand);
    totalBand += j - top;
  }

  if (totalBand > MAX_BAND_ENTRIES) unreachable();

  // Compute M^-1 * J^T * e_j on the fly and assemble A[j, k] = (J * M^-1 * J^T)[j, k]
  const MJ_TMP: usize = memory.data(12 * 8);
  for (let j: i32 = 0; j < n; j++) {
    const origJ = load<i32>(ROW_PERM_PTR + <usize>(j << 2));
    const bJA = load<i32>(J_BODY_A_PTR + <usize>(origJ << 2));
    const bJB = load<i32>(J_BODY_B_PTR + <usize>(origJ << 2));
    const jp = J_VALS_PTR + <usize>((origJ * 12) << 3);

    const invMA = bodyF64(bJA, 13);
    const invMB = bodyF64(bJB, 13);

    // M^-1 * J_j^T for block A (lin3, ang3) and block B (lin3, ang3)
    store<f64>(MJ_TMP + 0, invMA * load<f64>(jp + 0));
    store<f64>(MJ_TMP + 8, invMA * load<f64>(jp + 8));
    store<f64>(MJ_TMP + 16, invMA * load<f64>(jp + 16));

    const ax = load<f64>(jp + 24);
    const ay = load<f64>(jp + 32);
    const az = load<f64>(jp + 40);
    store<f64>(MJ_TMP + 24, bodyF64(bJA, 17) * ax + bodyF64(bJA, 18) * ay + bodyF64(bJA, 19) * az);
    store<f64>(MJ_TMP + 32, bodyF64(bJA, 20) * ax + bodyF64(bJA, 21) * ay + bodyF64(bJA, 22) * az);
    store<f64>(MJ_TMP + 40, bodyF64(bJA, 23) * ax + bodyF64(bJA, 24) * ay + bodyF64(bJA, 25) * az);

    store<f64>(MJ_TMP + 48, invMB * load<f64>(jp + 48));
    store<f64>(MJ_TMP + 56, invMB * load<f64>(jp + 56));
    store<f64>(MJ_TMP + 64, invMB * load<f64>(jp + 64));

    const bx = load<f64>(jp + 72);
    const by = load<f64>(jp + 80);
    const bz = load<f64>(jp + 88);
    store<f64>(MJ_TMP + 72, bodyF64(bJB, 17) * bx + bodyF64(bJB, 18) * by + bodyF64(bJB, 19) * bz);
    store<f64>(MJ_TMP + 80, bodyF64(bJB, 20) * bx + bodyF64(bJB, 21) * by + bodyF64(bJB, 22) * bz);
    store<f64>(MJ_TMP + 88, bodyF64(bJB, 23) * bx + bodyF64(bJB, 24) * by + bodyF64(bJB, 25) * bz);

    // Diagonal A[j,j] with Tikhonov cfm regularization 1e-7
    const dVal = simdDot6(jp, MJ_TMP) + simdDot6(jp + 48, MJ_TMP + 48) + 1e-7;
    store<f64>(DIAG_PTR + <usize>(j << 3), dVal);

    const top = load<i32>(COL_TOP_PTR + <usize>(j << 2));
    const off = load<i32>(COL_OFF_PTR + <usize>(j << 2));

    for (let k: i32 = top; k < j; k++) {
      const origK = load<i32>(ROW_PERM_PTR + <usize>(k << 2));
      const bKA = load<i32>(J_BODY_A_PTR + <usize>(origK << 2));
      const bKB = load<i32>(J_BODY_B_PTR + <usize>(origK << 2));
      const kp = J_VALS_PTR + <usize>((origK * 12) << 3);

      let aJK: f64 = 0.0;
      if (bKA == bJA) aJK += simdDot6(kp, MJ_TMP);
      if (bKA == bJB) aJK += simdDot6(kp, MJ_TMP + 48);
      if (bKB == bJA) aJK += simdDot6(kp + 48, MJ_TMP);
      if (bKB == bJB) aJK += simdDot6(kp + 48, MJ_TMP + 48);

      store<f64>(BAND_PTR + <usize>((off + (k - top)) << 3), aJK);
    }
  }

  return totalBand;
}
