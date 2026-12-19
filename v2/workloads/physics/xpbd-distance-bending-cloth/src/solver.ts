import {
  BEND_ALPHA,
  BEND_BATCH_CAP,
  BEND_COLOR_CNT,
  BEND_LAMBDA,
  BEND_P0,
  BEND_P1,
  BEND_P2,
  BEND_P3,
  BEND_REST_ANGLE,
  DIST_ALPHA,
  DIST_BATCH_CAP,
  DIST_COLOR_CNT,
  DIST_I0,
  DIST_I1,
  DIST_LAMBDA,
  DIST_REST,
  GRID_N,
  INV_MASS,
  NUM_BEND_COLORS,
  NUM_DIST_COLORS,
  NUM_VERTS,
  POS_X,
  POS_Y,
  POS_Z,
  PREV_X,
  PREV_Y,
  PREV_Z,
  VEL_X,
  VEL_Y,
  VEL_Z,
} from "./cloth";

@inline
function solveDistanceBatchSIMD(color: i32, invDt2: f32): void {
  const cnt = load<i32>(DIST_COLOR_CNT + (<usize>color << 2));
  const base = color * DIST_BATCH_CAP;
  const vInvDt2 = f32x4.splat(invDt2);
  const vEps = f32x4.splat(1e-7);

  for (let k: i32 = 0; k < cnt; k += 4) {
    const slotOff = <usize>(base + k) << 2;
    const i0_0 = load<i32>(DIST_I0 + slotOff + 0);
    const i0_1 = load<i32>(DIST_I0 + slotOff + 4);
    const i0_2 = load<i32>(DIST_I0 + slotOff + 8);
    const i0_3 = load<i32>(DIST_I0 + slotOff + 12);

    const i1_0 = load<i32>(DIST_I1 + slotOff + 0);
    const i1_1 = load<i32>(DIST_I1 + slotOff + 4);
    const i1_2 = load<i32>(DIST_I1 + slotOff + 8);
    const i1_3 = load<i32>(DIST_I1 + slotOff + 12);

    const o00 = <usize>i0_0 << 2;
    const o01 = <usize>i0_1 << 2;
    const o02 = <usize>i0_2 << 2;
    const o03 = <usize>i0_3 << 2;

    const o10 = <usize>i1_0 << 2;
    const o11 = <usize>i1_1 << 2;
    const o12 = <usize>i1_2 << 2;
    const o13 = <usize>i1_3 << 2;

    const x0 = f32x4(load<f32>(POS_X + o00), load<f32>(POS_X + o01), load<f32>(POS_X + o02), load<f32>(POS_X + o03));
    const y0 = f32x4(load<f32>(POS_Y + o00), load<f32>(POS_Y + o01), load<f32>(POS_Y + o02), load<f32>(POS_Y + o03));
    const z0 = f32x4(load<f32>(POS_Z + o00), load<f32>(POS_Z + o01), load<f32>(POS_Z + o02), load<f32>(POS_Z + o03));

    const x1 = f32x4(load<f32>(POS_X + o10), load<f32>(POS_X + o11), load<f32>(POS_X + o12), load<f32>(POS_X + o13));
    const y1 = f32x4(load<f32>(POS_Y + o10), load<f32>(POS_Y + o11), load<f32>(POS_Y + o12), load<f32>(POS_Y + o13));
    const z1 = f32x4(load<f32>(POS_Z + o10), load<f32>(POS_Z + o11), load<f32>(POS_Z + o12), load<f32>(POS_Z + o13));

    const w0 = f32x4(load<f32>(INV_MASS + o00), load<f32>(INV_MASS + o01), load<f32>(INV_MASS + o02), load<f32>(INV_MASS + o03));
    const w1 = f32x4(load<f32>(INV_MASS + o10), load<f32>(INV_MASS + o11), load<f32>(INV_MASS + o12), load<f32>(INV_MASS + o13));

    const dx = f32x4.sub(x0, x1);
    const dy = f32x4.sub(y0, y1);
    const dz = f32x4.sub(z0, z1);

    const distSq = f32x4.add(f32x4.mul(dx, dx), f32x4.add(f32x4.mul(dy, dy), f32x4.mul(dz, dz)));
    const dist = f32x4.sqrt(f32x4.max(distSq, vEps));

    const rest = v128.load(DIST_REST + slotOff);
    const alpha = f32x4.mul(v128.load(DIST_ALPHA + slotOff), vInvDt2);
    const lamOld = v128.load(DIST_LAMBDA + slotOff);

    const C = f32x4.sub(dist, rest);
    const wSum = f32x4.add(w0, w1);
    const denom = f32x4.add(f32x4.add(wSum, alpha), vEps);
    const dLambda = f32x4.div(f32x4.neg(f32x4.add(C, f32x4.mul(alpha, lamOld))), denom);
    const lamNew = f32x4.add(lamOld, dLambda);
    v128.store(DIST_LAMBDA + slotOff, lamNew);

    // Position delta factor = dLambda / dist
    const scale = f32x4.div(dLambda, dist);
    const s0 = f32x4.mul(w0, scale);
    const s1 = f32x4.mul(w1, scale);

    const nx0 = f32x4.add(x0, f32x4.mul(dx, s0));
    const ny0 = f32x4.add(y0, f32x4.mul(dy, s0));
    const nz0 = f32x4.add(z0, f32x4.mul(dz, s0));

    const nx1 = f32x4.sub(x1, f32x4.mul(dx, s1));
    const ny1 = f32x4.sub(y1, f32x4.mul(dy, s1));
    const nz1 = f32x4.sub(z1, f32x4.mul(dz, s1));

    // Scatter updated vertex positions back to SoA buffers
    store<f32>(POS_X + o00, f32x4.extract_lane(nx0, 0));
    store<f32>(POS_X + o01, f32x4.extract_lane(nx0, 1));
    store<f32>(POS_X + o02, f32x4.extract_lane(nx0, 2));
    store<f32>(POS_X + o03, f32x4.extract_lane(nx0, 3));

    store<f32>(POS_Y + o00, f32x4.extract_lane(ny0, 0));
    store<f32>(POS_Y + o01, f32x4.extract_lane(ny0, 1));
    store<f32>(POS_Y + o02, f32x4.extract_lane(ny0, 2));
    store<f32>(POS_Y + o03, f32x4.extract_lane(ny0, 3));

    store<f32>(POS_Z + o00, f32x4.extract_lane(nz0, 0));
    store<f32>(POS_Z + o01, f32x4.extract_lane(nz0, 1));
    store<f32>(POS_Z + o02, f32x4.extract_lane(nz0, 2));
    store<f32>(POS_Z + o03, f32x4.extract_lane(nz0, 3));

    store<f32>(POS_X + o10, f32x4.extract_lane(nx1, 0));
    store<f32>(POS_X + o11, f32x4.extract_lane(nx1, 1));
    store<f32>(POS_X + o12, f32x4.extract_lane(nx1, 2));
    store<f32>(POS_X + o13, f32x4.extract_lane(nx1, 3));

    store<f32>(POS_Y + o10, f32x4.extract_lane(ny1, 0));
    store<f32>(POS_Y + o11, f32x4.extract_lane(ny1, 1));
    store<f32>(POS_Y + o12, f32x4.extract_lane(ny1, 2));
    store<f32>(POS_Y + o13, f32x4.extract_lane(ny1, 3));

    store<f32>(POS_Z + o10, f32x4.extract_lane(nz1, 0));
    store<f32>(POS_Z + o11, f32x4.extract_lane(nz1, 1));
    store<f32>(POS_Z + o12, f32x4.extract_lane(nz1, 2));
    store<f32>(POS_Z + o13, f32x4.extract_lane(nz1, 3));
  }
}

@inline
function solveDihedralBendingColor(color: i32, invDt2: f32): void {
  const cnt = load<i32>(BEND_COLOR_CNT + (<usize>color << 2));
  const base = color * BEND_BATCH_CAP;

  for (let k: i32 = 0; k < cnt; k++) {
    const slotOff = <usize>(base + k) << 2;
    const o0 = <usize>load<i32>(BEND_P0 + slotOff) << 2;
    const o1 = <usize>load<i32>(BEND_P1 + slotOff) << 2;
    const o2 = <usize>load<i32>(BEND_P2 + slotOff) << 2;
    const o3 = <usize>load<i32>(BEND_P3 + slotOff) << 2;

    const w0 = load<f32>(INV_MASS + o0);
    const w1 = load<f32>(INV_MASS + o1);
    const w2 = load<f32>(INV_MASS + o2);
    const w3 = load<f32>(INV_MASS + o3);
    if (w0 + w1 + w2 + w3 == 0.0) continue;

    // Wing-tip distance bending approximation across (p2, p3) plus dihedral angle sign
    // Wait: full dihedral angle gradient (Bridson / Müller 2007):
    // Translate origin to p0: e = p1 - p0, a = p2 - p0, b = p3 - p0
    const p0x = load<f32>(POS_X + o0), p0y = load<f32>(POS_Y + o0), p0z = load<f32>(POS_Z + o0);
    const ex = load<f32>(POS_X + o1) - p0x, ey = load<f32>(POS_Y + o1) - p0y, ez = load<f32>(POS_Z + o1) - p0z;
    const ax = load<f32>(POS_X + o2) - p0x, ay = load<f32>(POS_Y + o2) - p0y, az = load<f32>(POS_Z + o2) - p0z;
    const bx = load<f32>(POS_X + o3) - p0x, by = load<f32>(POS_Y + o3) - p0y, bz = load<f32>(POS_Z + o3) - p0z;

    // n1 = e x a, n2 = b x e
    let n1x = ey * az - ez * ay, n1y = ez * ax - ex * az, n1z = ex * ay - ey * ax;
    let n2x = by * ez - bz * ey, n2y = bz * ex - bx * ez, n2z = bx * ey - by * ex;

    const l1 = Mathf.sqrt(n1x * n1x + n1y * n1y + n1z * n1z);
    const l2 = Mathf.sqrt(n2x * n2x + n2y * n2y + n2z * n2z);
    const el = Mathf.sqrt(ex * ex + ey * ey + ez * ez);
    if (l1 < 1e-6 || l2 < 1e-6 || el < 1e-6) continue;

    n1x /= l1; n1y /= l1; n1z /= l1;
    n2x /= l2; n2y /= l2; n2z /= l2;

    let d = n1x * n2x + n1y * n2y + n1z * n2z;
    if (d > 1.0) d = 1.0;
    if (d < -1.0) d = -1.0;

    // Dihedral constraint C = acos(d) - restAngle
    const phi = Mathf.acos(d);
    const restAngle = load<f32>(BEND_REST_ANGLE + slotOff);
    const C = phi - restAngle;
    if (Mathf.abs(C) < 1e-5) continue;

    // Gradients q2, q3, q1, q0 for C = acos(n1 . n2)
    // q2 = (e x n2 + d * (n1 x e)) / (|n1| * sqrt(1 - d^2)) ... simplified stable form via cross products:
    const sinPhi: f32 = Mathf.sqrt(Mathf.max(<f32>1.0 - d * d, <f32>1e-6));
    const invDen1: f32 = <f32>1.0 / (l1 * sinPhi);
    const invDen2: f32 = <f32>1.0 / (l2 * sinPhi);

    // (n2 - d * n1) x e -> grad wrt a (p2)
    const u1x = n2x - d * n1x, u1y = n2y - d * n1y, u1z = n2z - d * n1z;
    const q2x = -(u1y * ez - u1z * ey) * invDen1;
    const q2y = -(u1z * ex - u1x * ez) * invDen1;
    const q2z = -(u1x * ey - u1y * ex) * invDen1;

    // e x (n1 - d * n2) -> grad wrt b (p3)
    const u2x = n1x - d * n2x, u2y = n1y - d * n2y, u2z = n1z - d * n2z;
    const q3x = -(ey * u2z - ez * u2y) * invDen2;
    const q3y = -(ez * u2x - ex * u2z) * invDen2;
    const q3z = -(ex * u2y - ey * u2x) * invDen2;

    // grad wrt e (= p1 - p0)
    const q1x = ((u1y * az - u1z * ay) * invDen1) + ((by * u2z - bz * u2y) * invDen2);
    const q1y = ((u1z * ax - u1x * az) * invDen1) + ((bz * u2x - bx * u2z) * invDen2);
    const q1z = ((u1x * ay - u1y * ax) * invDen1) + ((bx * u2y - by * u2x) * invDen2);

    const q0x = -(q1x + q2x + q3x);
    const q0y = -(q1y + q2y + q3y);
    const q0z = -(q1z + q2z + q3z);

    const wSum =
      w0 * (q0x * q0x + q0y * q0y + q0z * q0z) +
      w1 * (q1x * q1x + q1y * q1y + q1z * q1z) +
      w2 * (q2x * q2x + q2y * q2y + q2z * q2z) +
      w3 * (q3x * q3x + q3y * q3y + q3z * q3z);

    const alpha: f32 = load<f32>(BEND_ALPHA + slotOff) * invDt2;
    const lamOld: f32 = load<f32>(BEND_LAMBDA + slotOff);
    const dLambda: f32 = -(C + alpha * lamOld) / (wSum + alpha + <f32>1e-7);
    store<f32>(BEND_LAMBDA + slotOff, lamOld + dLambda);

    store<f32>(POS_X + o0, p0x + dLambda * w0 * q0x);
    store<f32>(POS_Y + o0, p0y + dLambda * w0 * q0y);
    store<f32>(POS_Z + o0, p0z + dLambda * w0 * q0z);

    store<f32>(POS_X + o1, load<f32>(POS_X + o1) + dLambda * w1 * q1x);
    store<f32>(POS_Y + o1, load<f32>(POS_Y + o1) + dLambda * w1 * q1y);
    store<f32>(POS_Z + o1, load<f32>(POS_Z + o1) + dLambda * w1 * q1z);

    store<f32>(POS_X + o2, load<f32>(POS_X + o2) + dLambda * w2 * q2x);
    store<f32>(POS_Y + o2, load<f32>(POS_Y + o2) + dLambda * w2 * q2y);
    store<f32>(POS_Z + o2, load<f32>(POS_Z + o2) + dLambda * w2 * q2z);

    store<f32>(POS_X + o3, load<f32>(POS_X + o3) + dLambda * w3 * q3x);
    store<f32>(POS_Y + o3, load<f32>(POS_Y + o3) + dLambda * w3 * q3y);
    store<f32>(POS_Z + o3, load<f32>(POS_Z + o3) + dLambda * w3 * q3z);
  }
}

export function stepClothFrame(frameIdx: i32, frameDt: f32, substeps: i32): void {
  const dt: f32 = frameDt / <f32>substeps;
  const invDt: f32 = 1.0 / dt;
  const invDt2: f32 = invDt * invDt;
  const time: f32 = <f32>frameIdx * frameDt;

  // Dynamic wind gust vector
  const windX: f32 = 2.8 * Mathf.sin(time * 2.1);
  const windY: f32 = 1.2 * Mathf.cos(time * 1.4);
  const windZ: f32 = 4.6 + 2.4 * Mathf.sin(time * 3.3);

  // Sphere obstacle positioned below hanging cloth
  const sphX: f32 = 0.15;
  const sphY: f32 = 1.25;
  const sphZ: f32 = 0.95;
  const sphR: f32 = 0.78;

  for (let s: i32 = 0; s < substeps; s++) {
    // 1. Predict vertex positions in SIMD128 4-wide chunks
    const vDt = f32x4.splat(dt);
    const vGravDt = f32x4.splat(-9.81 * dt);
    const vDamp = f32x4.splat(0.996);
    const vWindX = f32x4.splat(windX * dt);
    const vWindY = f32x4.splat(windY * dt);
    const vWindZ = f32x4.splat(windZ * dt);
    const vZero = f32x4.splat(0.0);

    for (let i: i32 = 0; i < NUM_VERTS; i += 4) {
      const off = <usize>i << 2;
      const w = v128.load(INV_MASS + off);
      const mask = f32x4.gt(w, vZero);

      const px = v128.load(POS_X + off);
      const py = v128.load(POS_Y + off);
      const pz = v128.load(POS_Z + off);
      v128.store(PREV_X + off, px);
      v128.store(PREV_Y + off, py);
      v128.store(PREV_Z + off, pz);

      let vx = f32x4.mul(v128.load(VEL_X + off), vDamp);
      let vy = f32x4.mul(v128.load(VEL_Y + off), vDamp);
      let vz = f32x4.mul(v128.load(VEL_Z + off), vDamp);

      // Apply gravity + aerodynamic wind force proportional to invMass
      const wFactor = f32x4.mul(w, f32x4.splat(0.015));
      vx = f32x4.add(vx, f32x4.mul(vWindX, wFactor));
      vy = f32x4.add(vy, f32x4.add(vGravDt, f32x4.mul(vWindY, wFactor)));
      vz = f32x4.add(vz, f32x4.mul(vWindZ, wFactor));

      vx = v128.bitselect(vx, vZero, mask);
      vy = v128.bitselect(vy, vZero, mask);
      vz = v128.bitselect(vz, vZero, mask);

      v128.store(VEL_X + off, vx);
      v128.store(VEL_Y + off, vy);
      v128.store(VEL_Z + off, vz);

      v128.store(POS_X + off, f32x4.add(px, f32x4.mul(vx, vDt)));
      v128.store(POS_Y + off, f32x4.add(py, f32x4.mul(vy, vDt)));
      v128.store(POS_Z + off, f32x4.add(pz, f32x4.mul(vz, vDt)));
    }

    // 2. Reset XPBD Lagrange multipliers at start of substep (bulk-memory fill)
    memory.fill(DIST_LAMBDA, 0, <usize>NUM_DIST_COLORS * <usize>DIST_BATCH_CAP * 4);
    memory.fill(BEND_LAMBDA, 0, <usize>NUM_BEND_COLORS * <usize>BEND_BATCH_CAP * 4);

    // 3. Solve graph-colored distance + dihedral bending constraints
    for (let c: i32 = 0; c < NUM_DIST_COLORS; c++) {
      solveDistanceBatchSIMD(c, invDt2);
    }
    for (let c: i32 = 0; c < NUM_BEND_COLORS; c++) {
      solveDihedralBendingColor(c, invDt2);
    }

    // 4. Resolve sphere SDF and ground plane contacts
    for (let i: i32 = 0; i < NUM_VERTS; i++) {
      const off = <usize>i << 2;
      if (load<f32>(INV_MASS + off) == 0.0) continue;
      let px = load<f32>(POS_X + off);
      let py = load<f32>(POS_Y + off);
      let pz = load<f32>(POS_Z + off);

      const dx = px - sphX;
      const dy = py - sphY;
      const dz = pz - sphZ;
      const d2 = dx * dx + dy * dy + dz * dz;
      if (d2 < sphR * sphR && d2 > 1e-8) {
        const d = Mathf.sqrt(d2);
        const s = sphR / d;
        px = sphX + dx * s;
        py = sphY + dy * s;
        pz = sphZ + dz * s;
      }
      if (py < 0.02) py = 0.02;

      store<f32>(POS_X + off, px);
      store<f32>(POS_Y + off, py);
      store<f32>(POS_Z + off, pz);
    }

    // 5. Update velocities via XPBD position difference in SIMD128
    const vInvDt = f32x4.splat(invDt);
    for (let i: i32 = 0; i < NUM_VERTS; i += 4) {
      const off = <usize>i << 2;
      v128.store(VEL_X + off, f32x4.mul(f32x4.sub(v128.load(POS_X + off), v128.load(PREV_X + off)), vInvDt));
      v128.store(VEL_Y + off, f32x4.mul(f32x4.sub(v128.load(POS_Y + off), v128.load(PREV_Y + off)), vInvDt));
      v128.store(VEL_Z + off, f32x4.mul(f32x4.sub(v128.load(POS_Z + off), v128.load(PREV_Z + off)), vInvDt));
    }
  }
}

export function measureMaxStretch(): f32 {
  let maxErr: f32 = 0.0;
  // Check warp structural edges (color 0 and 1)
  for (let col: i32 = 0; col < 2; col++) {
    const cnt = load<i32>(DIST_COLOR_CNT + (<usize>col << 2));
    const base = col * DIST_BATCH_CAP;
    for (let k: i32 = 0; k < cnt; k++) {
      const slotOff = <usize>(base + k) << 2;
      const i0 = load<i32>(DIST_I0 + slotOff);
      const i1 = load<i32>(DIST_I1 + slotOff);
      if (i0 == 0 && i1 == 0) continue;
      const o0 = <usize>i0 << 2;
      const o1 = <usize>i1 << 2;
      const dx = load<f32>(POS_X + o0) - load<f32>(POS_X + o1);
      const dy = load<f32>(POS_Y + o0) - load<f32>(POS_Y + o1);
      const dz = load<f32>(POS_Z + o0) - load<f32>(POS_Z + o1);
      const d = Mathf.sqrt(dx * dx + dy * dy + dz * dz);
      const rest = load<f32>(DIST_REST + slotOff);
      const err = Mathf.abs(d - rest) / rest;
      if (err > maxErr) maxErr = err;
    }
  }
  return maxErr;
}
