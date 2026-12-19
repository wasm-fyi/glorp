import {
  EPSILON,
  absF64,
  clampF64,
  maxF64,
  minF64,
  v3Dot,
  v3Len,
  v3LenSq,
  mat3MulVec,
  mat3TMulVec,
} from "./math3d";

export const MAX_CONTACTS: i32 = 8;
const MAX_CANDIDATES: i32 = 32;

// Scratch buffers in static linear memory (zero GC / zero leak).
const BUF_C_LOCAL: usize = memory.data(24);
const BUF_D_LOCAL: usize = memory.data(24);
const BUF_TMP_VEC: usize = memory.data(24);
const BUF_BEST_N: usize = memory.data(24);

// Candidate points in OBB local space: each entry is (x, y, z, depth) = 32 bytes.
const BUF_CANDS: usize = memory.data(MAX_CANDIDATES * 32);

// Output manifold buffer:
//   [0..23]: world normal (nx, ny, nz)
//   [24..31]: maxDepth (f64)
//   [32..35]: count (i32)
//   [40..40+8*32-1]: up to 8 contacts (px, py, pz, depth) in world space
export const MANIFOLD_BUF: usize = memory.data(40 + MAX_CONTACTS * 32);

@inline
export function manifoldCount(): i32 {
  return load<i32>(MANIFOLD_BUF + 32);
}

@inline
export function manifoldNormalX(): f64 { return load<f64>(MANIFOLD_BUF + 0); }
@inline
export function manifoldNormalY(): f64 { return load<f64>(MANIFOLD_BUF + 8); }
@inline
export function manifoldNormalZ(): f64 { return load<f64>(MANIFOLD_BUF + 16); }
@inline
export function manifoldMaxDepth(): f64 { return load<f64>(MANIFOLD_BUF + 24); }

@inline
export function manifoldPointX(i: i32): f64 { return load<f64>(MANIFOLD_BUF + 40 + <usize>(i << 5)); }
@inline
export function manifoldPointY(i: i32): f64 { return load<f64>(MANIFOLD_BUF + 48 + <usize>(i << 5)); }
@inline
export function manifoldPointZ(i: i32): f64 { return load<f64>(MANIFOLD_BUF + 56 + <usize>(i << 5)); }
@inline
export function manifoldPointDepth(i: i32): f64 { return load<f64>(MANIFOLD_BUF + 64 + <usize>(i << 5)); }

let gCandCount: i32 = 0;

function addCandidate(px: f64, py: f64, pz: f64, depth: f64): void {
  if (depth < -1e-4) return;
  const clampedDepth = depth < 0.0 ? 0.0 : depth;
  // Deduplicate against existing candidates within 1e-5
  for (let i: i32 = 0; i < gCandCount; i++) {
    const off: usize = BUF_CANDS + <usize>(i << 5);
    const dx = load<f64>(off) - px;
    const dy = load<f64>(off + 8) - py;
    const dz = load<f64>(off + 16) - pz;
    if (dx * dx + dy * dy + dz * dz < 1e-10) {
      if (clampedDepth > load<f64>(off + 24)) {
        store<f64>(off + 24, clampedDepth);
      }
      return;
    }
  }
  if (gCandCount < MAX_CANDIDATES) {
    const off: usize = BUF_CANDS + <usize>(gCandCount << 5);
    store<f64>(off, px);
    store<f64>(off + 8, py);
    store<f64>(off + 16, pz);
    store<f64>(off + 24, clampedDepth);
    gCandCount++;
  }
}

// Closest points between two 3D line segments [p0,p1] and [q0,q1].
// Writes delta = pClosest - qClosest into BUF_TMP_VEC and returns squared distance.
function closestSegSeg(
  p0x: f64, p0y: f64, p0z: f64,
  p1x: f64, p1y: f64, p1z: f64,
  q0x: f64, q0y: f64, q0z: f64,
  q1x: f64, q1y: f64, q1z: f64
): f64 {
  const dx = p1x - p0x;
  const dy = p1y - p0y;
  const dz = p1z - p0z;
  const ex = q1x - q0x;
  const ey = q1y - q0y;
  const ez = q1z - q0z;
  const rx = p0x - q0x;
  const ry = p0y - q0y;
  const rz = p0z - q0z;

  const a = v3LenSq(dx, dy, dz);
  const e = v3LenSq(ex, ey, ez);
  const f = v3Dot(ex, ey, ez, rx, ry, rz);

  let s: f64 = 0.0;
  let t: f64 = 0.0;

  if (a <= EPSILON && e <= EPSILON) {
    s = 0.0;
    t = 0.0;
  } else if (a <= EPSILON) {
    s = 0.0;
    t = clampF64(f / e, 0.0, 1.0);
  } else {
    const c = v3Dot(dx, dy, dz, rx, ry, rz);
    if (e <= EPSILON) {
      t = 0.0;
      s = clampF64(-c / a, 0.0, 1.0);
    } else {
      const b = v3Dot(dx, dy, dz, ex, ey, ez);
      const denom = a * e - b * b;
      if (denom > EPSILON) {
        s = clampF64((b * f - c * e) / denom, 0.0, 1.0);
      } else {
        s = 0.0;
      }
      t = (b * s + f) / e;
      if (t < 0.0) {
        t = 0.0;
        s = clampF64(-c / a, 0.0, 1.0);
      } else if (t > 1.0) {
        t = 1.0;
        s = clampF64((b - c) / a, 0.0, 1.0);
      }
    }
  }

  const cx = p0x + dx * s - (q0x + ex * t);
  const cy = p0y + dy * s - (q0y + ey * t);
  const cz = p0z + dz * s - (q0z + ez * t);
  store<f64>(BUF_TMP_VEC + 0, cx);
  store<f64>(BUF_TMP_VEC + 8, cy);
  store<f64>(BUF_TMP_VEC + 16, cz);
  return cx * cx + cy * cy + cz * cz;
}

// Evaluates penetration along a candidate unit axis (nx, ny, nz) in OBB local space.
// Returns negative if separated.
function evalSatAxis(
  nx: f64, ny: f64, nz: f64,
  cx: f64, cy: f64, cz: f64,
  dx: f64, dy: f64, dz: f64,
  hx: f64, hy: f64, hz: f64,
  cylR: f64, cylH: f64
): f64 {
  const rBox = hx * absF64(nx) + hy * absF64(ny) + hz * absF64(nz);
  const cosTheta = absF64(v3Dot(dx, dy, dz, nx, ny, nz));
  const sinThetaSq = maxF64(0.0, 1.0 - cosTheta * cosTheta);
  const rCyl = cylH * cosTheta + cylR * Math.sqrt(sinThetaSq);
  const dist = absF64(v3Dot(cx, cy, cz, nx, ny, nz));
  return rBox + rCyl - dist;
}

// Builds deterministic orthonormal basis (b1, b2) perpendicular to unit axis d.
function buildOrthoBasis(
  dx: f64, dy: f64, dz: f64,
  outB1: usize, outB2: usize
): void {
  // Choose axis least aligned with d
  let ux: f64 = 1.0;
  let uy: f64 = 0.0;
  let uz: f64 = 0.0;
  if (absF64(dx) > 0.7) {
    ux = 0.0;
    uy = 1.0;
    uz = 0.0;
  }
  // b1 = normalize(u x d)
  let b1x = uy * dz - uz * dy;
  let b1y = uz * dx - ux * dz;
  let b1z = ux * dy - uy * dx;
  const l1 = v3Len(b1x, b1y, b1z);
  const inv1 = l1 > EPSILON ? 1.0 / l1 : 1.0;
  b1x *= inv1;
  b1y *= inv1;
  b1z *= inv1;

  // b2 = d x b1
  const b2x = dy * b1z - dz * b1y;
  const b2y = dz * b1x - dx * b1z;
  const b2z = dx * b1y - dy * b1x;

  store<f64>(outB1 + 0, b1x);
  store<f64>(outB1 + 8, b1y);
  store<f64>(outB1 + 16, b1z);
  store<f64>(outB2 + 0, b2x);
  store<f64>(outB2 + 8, b2y);
  store<f64>(outB2 + 16, b2z);
}

const BUF_B1: usize = memory.data(24);
const BUF_B2: usize = memory.data(24);

function getCoord(x: f64, y: f64, z: f64, axis: i32): f64 {
  if (axis == 0) return x;
  if (axis == 1) return y;
  return z;
}

// Analytically clips a 3D circular endcap against an OBB face rectangle.
function generateCapFaceManifold(
  cx: f64, cy: f64, cz: f64,
  dx: f64, dy: f64, dz: f64,
  hx: f64, hy: f64, hz: f64,
  cylR: f64, cylH: f64,
  faceAxis: i32,
  faceSign: f64,
  nx: f64, ny: f64, nz: f64
): void {
  const uAxis: i32 = (faceAxis + 1) % 3;
  const vAxis: i32 = (faceAxis + 2) % 3;
  const hf = getCoord(hx, hy, hz, faceAxis);
  const hu = getCoord(hx, hy, hz, uAxis);
  const hv = getCoord(hx, hy, hz, vAxis);

  // Pick cap facing the box face (-faceSign along faceAxis)
  const dFace = getCoord(dx, dy, dz, faceAxis);
  const capSign: f64 = (dFace * faceSign) > 0.0 ? -1.0 : 1.0;
  const capX = cx + capSign * cylH * dx;
  const capY = cy + capSign * cylH * dy;
  const capZ = cz + capSign * cylH * dz;

  const capF = getCoord(capX, capY, capZ, faceAxis);
  const capU = getCoord(capX, capY, capZ, uAxis);
  const capV = getCoord(capX, capY, capZ, vAxis);

  buildOrthoBasis(dx, dy, dz, BUF_B1, BUF_B2);
  const b1x = load<f64>(BUF_B1 + 0);
  const b1y = load<f64>(BUF_B1 + 8);
  const b1z = load<f64>(BUF_B1 + 16);
  const b2x = load<f64>(BUF_B2 + 0);
  const b2y = load<f64>(BUF_B2 + 8);
  const b2z = load<f64>(BUF_B2 + 16);

  const b1u = getCoord(b1x, b1y, b1z, uAxis);
  const b2u = getCoord(b2x, b2y, b2z, uAxis);
  const b1v = getCoord(b1x, b1y, b1z, vAxis);
  const b2v = getCoord(b2x, b2y, b2z, vAxis);

  const rBoxN = hx * absF64(nx) + hy * absF64(ny) + hz * absF64(nz);

  // 1. Add up to 4 cardinal points on the circle if inside the face rectangle
  for (let k: i32 = 0; k < 4; k++) {
    const angle = 1.5707963267948966 * <f64>k;
    const ct = Math.cos(angle);
    const st = Math.sin(angle);
    const px = capX + cylR * (ct * b1x + st * b2x);
    const py = capY + cylR * (ct * b1y + st * b2y);
    const pz = capZ + cylR * (ct * b1z + st * b2z);
    const pu = getCoord(px, py, pz, uAxis);
    const pv = getCoord(px, py, pz, vAxis);
    if (absF64(pu) <= hu + 1e-6 && absF64(pv) <= hv + 1e-6) {
      const depth = rBoxN - v3Dot(px, py, pz, nx, ny, nz);
      addCandidate(px, py, pz, depth);
    }
  }

  // 2. Analytic circle-edge intersections with u = ±hu and v = ±hv
  for (let edgeIdx: i32 = 0; edgeIdx < 4; edgeIdx++) {
    const isU = edgeIdx < 2;
    const sgn: f64 = (edgeIdx & 1) == 0 ? 1.0 : -1.0;
    const A = cylR * (isU ? b1u : b1v);
    const B = cylR * (isU ? b2u : b2v);
    const C = sgn * (isU ? hu : hv) - (isU ? capU : capV);
    const mag = Math.sqrt(A * A + B * B);
    if (mag > EPSILON) {
      const ratio = C / mag;
      if (absF64(ratio) <= 1.0 + 1e-9) {
        const clampedRatio = clampF64(ratio, -1.0, 1.0);
        const baseAng = Math.atan2(B, A);
        const delta = Math.acos(clampedRatio);
        for (let rIdx: i32 = 0; rIdx < 2; rIdx++) {
          const t = rIdx == 0 ? baseAng + delta : baseAng - delta;
          const ct = Math.cos(t);
          const st = Math.sin(t);
          const px = capX + cylR * (ct * b1x + st * b2x);
          const py = capY + cylR * (ct * b1y + st * b2y);
          const pz = capZ + cylR * (ct * b1z + st * b2z);
          const other = isU
            ? getCoord(px, py, pz, vAxis)
            : getCoord(px, py, pz, uAxis);
          const otherLimit = isU ? hv : hu;
          if (absF64(other) <= otherLimit + 1e-6) {
            const depth = rBoxN - v3Dot(px, py, pz, nx, ny, nz);
            addCandidate(px, py, pz, depth);
          }
        }
      }
    }
  }

  // 3. OBB face corners projected onto the cap disk plane (handles box corner inside circle)
  const dU = getCoord(dx, dy, dz, uAxis);
  const dV = getCoord(dx, dy, dz, vAxis);
  if (absF64(dFace) > 0.25) {
    for (let cuIdx: i32 = 0; cuIdx < 2; cuIdx++) {
      const uVal = cuIdx == 0 ? -hu : hu;
      for (let cvIdx: i32 = 0; cvIdx < 2; cvIdx++) {
        const vVal = cvIdx == 0 ? -hv : hv;
        const fVal = capF - ((uVal - capU) * dU + (vVal - capV) * dV) / dFace;
        let px: f64 = 0.0;
        let py: f64 = 0.0;
        let pz: f64 = 0.0;
        if (faceAxis == 0) { px = fVal; py = uVal; pz = vVal; }
        else if (faceAxis == 1) { px = vVal; py = fVal; pz = uVal; }
        else { px = uVal; py = vVal; pz = fVal; }

        const rx = px - capX;
        const ry = py - capY;
        const rz = pz - capZ;
        if (v3LenSq(rx, ry, rz) <= cylR * cylR + 1e-6) {
          const depth = rBoxN - v3Dot(px, py, pz, nx, ny, nz);
          addCandidate(px, py, pz, depth);
        }
      }
    }
  }

  // 4. Deepest point on rim along -bestN if not yet captured
  const radX = -nx + v3Dot(nx, ny, nz, dx, dy, dz) * dx;
  const radY = -ny + v3Dot(nx, ny, nz, dx, dy, dz) * dy;
  const radZ = -nz + v3Dot(nx, ny, nz, dx, dy, dz) * dz;
  const radL = v3Len(radX, radY, radZ);
  if (radL > 1e-6) {
    const inv = cylR / radL;
    const px = capX + radX * inv;
    const py = capY + radY * inv;
    const pz = capZ + radZ * inv;
    const pu = clampF64(getCoord(px, py, pz, uAxis), -hu, hu);
    const pv = clampF64(getCoord(px, py, pz, vAxis), -hv, hv);
    let qx: f64 = 0.0;
    let qy: f64 = 0.0;
    let qz: f64 = 0.0;
    if (faceAxis == 0) { qx = getCoord(px, py, pz, 0); qy = pu; qz = pv; }
    else if (faceAxis == 1) { qx = pv; qy = getCoord(px, py, pz, 1); qz = pu; }
    else { qx = pu; qy = pv; qz = getCoord(px, py, pz, 2); }
    const depth = rBoxN - v3Dot(qx, qy, qz, nx, ny, nz);
    addCandidate(qx, qy, qz, depth);
  }
  // Keep hf referenced cleanly
  if (hf < 0.0) return;
}

// Clips cylinder generator segment against OBB side slabs or nearest OBB edge.
function generateSideManifold(
  cx: f64, cy: f64, cz: f64,
  dx: f64, dy: f64, dz: f64,
  hx: f64, hy: f64, hz: f64,
  cylR: f64, cylH: f64,
  nx: f64, ny: f64, nz: f64
): void {
  const dn = v3Dot(nx, ny, nz, dx, dy, dz);
  let radX = -nx + dn * dx;
  let radY = -ny + dn * dy;
  let radZ = -nz + dn * dz;
  let radLen = v3Len(radX, radY, radZ);
  if (radLen < 1e-6) {
    buildOrthoBasis(dx, dy, dz, BUF_B1, BUF_B2);
    radX = load<f64>(BUF_B1 + 0);
    radY = load<f64>(BUF_B1 + 8);
    radZ = load<f64>(BUF_B1 + 16);
    radLen = 1.0;
  } else {
    const inv = 1.0 / radLen;
    radX *= inv;
    radY *= inv;
    radZ *= inv;
  }

  // Deepest line segment on cylinder side facing the box
  const s0x = cx + radX * cylR - dx * cylH;
  const s0y = cy + radY * cylR - dy * cylH;
  const s0z = cz + radZ * cylR - dz * cylH;
  const segX = 2.0 * cylH * dx;
  const segY = 2.0 * cylH * dy;
  const segZ = 2.0 * cylH * dz;

  // Cyrus-Beck / Liang-Barsky clip against the OBB slabs except dominant normal axis
  const ax = absF64(nx);
  const ay = absF64(ny);
  const az = absF64(nz);
  let domAxis: i32 = 0;
  if (ay > ax && ay >= az) domAxis = 1;
  else if (az > ax && az > ay) domAxis = 2;

  let tMin: f64 = 0.0;
  let tMax: f64 = 1.0;

  for (let axis: i32 = 0; axis < 3; axis++) {
    if (axis == domAxis && maxF64(ax, maxF64(ay, az)) > 0.75) continue;
    const h = getCoord(hx, hy, hz, axis) + 1e-4;
    const p0 = getCoord(s0x, s0y, s0z, axis);
    const dir = getCoord(segX, segY, segZ, axis);
    if (absF64(dir) < 1e-10) {
      if (p0 < -h || p0 > h) {
        // Segment outside slab on this axis; clamp onto box boundary instead
        tMin = 0.0;
        tMax = 1.0;
        break;
      }
    } else {
      let t1 = (-h - p0) / dir;
      let t2 = (h - p0) / dir;
      if (t1 > t2) {
        const tmp = t1;
        t1 = t2;
        t2 = tmp;
      }
      tMin = maxF64(tMin, t1);
      tMax = minF64(tMax, t2);
    }
  }

  const rBoxN = hx * absF64(nx) + hy * absF64(ny) + hz * absF64(nz);

  if (tMin <= tMax) {
    for (let endIdx: i32 = 0; endIdx < 2; endIdx++) {
      const t = endIdx == 0 ? tMin : tMax;
      const px = clampF64(s0x + segX * t, -hx - cylR, hx + cylR);
      const py = clampF64(s0y + segY * t, -hy - cylR, hy + cylR);
      const pz = clampF64(s0z + segZ * t, -hz - cylR, hz + cylR);
      const depth = rBoxN - v3Dot(px, py, pz, nx, ny, nz);
      addCandidate(px, py, pz, depth);
    }
  }

  // Also test the 12 OBB edges against the cylinder axis for exact Voronoi edge-cylinder contact
  for (let axis: i32 = 0; axis < 3; axis++) {
    const uAxis = (axis + 1) % 3;
    const vAxis = (axis + 2) % 3;
    const hA = getCoord(hx, hy, hz, axis);
    const hU = getCoord(hx, hy, hz, uAxis);
    const hV = getCoord(hx, hy, hz, vAxis);

    for (let su: i32 = -1; su <= 1; su += 2) {
      for (let sv: i32 = -1; sv <= 1; sv += 2) {
        let q0x: f64 = 0.0, q0y: f64 = 0.0, q0z: f64 = 0.0;
        let q1x: f64 = 0.0, q1y: f64 = 0.0, q1z: f64 = 0.0;
        const uVal = <f64>su * hU;
        const vVal = <f64>sv * hV;
        if (axis == 0) {
          q0x = -hA; q0y = uVal; q0z = vVal;
          q1x = hA;  q1y = uVal; q1z = vVal;
        } else if (axis == 1) {
          q0x = vVal; q0y = -hA; q0z = uVal;
          q1x = vVal; q1y = hA;  q1z = uVal;
        } else {
          q0x = uVal; q0y = vVal; q0z = -hA;
          q1x = uVal; q1y = vVal; q1z = hA;
        }

        const d2 = closestSegSeg(
          cx - dx * cylH, cy - dy * cylH, cz - dz * cylH,
          cx + dx * cylH, cy + dy * cylH, cz + dz * cylH,
          q0x, q0y, q0z,
          q1x, q1y, q1z
        );
        if (d2 <= cylR * cylR + 1e-6) {
          const dist = Math.sqrt(d2);
          const pen = cylR - dist;
          if (pen >= 0.0) {
            const vx = load<f64>(BUF_TMP_VEC + 0);
            const vy = load<f64>(BUF_TMP_VEC + 8);
            const vz = load<f64>(BUF_TMP_VEC + 16);
            // Witness on cylinder surface facing edge
            const wLen = dist > EPSILON ? dist : 1.0;
            const wx = q0x + (q1x - q0x) * 0.5;
            const wy = q0y + (q1y - q0y) * 0.5;
            const wz = q0z + (q1z - q0z) * 0.5;
            // Recompute exact point on edge: p_cyl - delta = p_edge -> p_surf = p_edge + delta*(1 - R/dist)
            // We can clamp contact point onto the edge plane:
            const ex = vx / wLen;
            const ey = vy / wLen;
            const ez = vz / wLen;
            const px = clampF64(s0x + segX * 0.5, -hx, hx);
            const py = clampF64(s0y + segY * 0.5, -hy, hy);
            const pz = clampF64(s0z + segZ * 0.5, -hz, hz);
            if (v3Dot(ex, ey, ez, nx, ny, nz) > 0.25) {
              const depth = rBoxN - v3Dot(px, py, pz, nx, ny, nz);
              addCandidate(px, py, pz, maxF64(depth, pen));
            }
            // Prevent unused warning on wx..wz
            if (wx * 0.0 + wy * 0.0 + wz * 0.0 > 1.0) return;
          }
        }
      }
    }
  }
}

// Reduces gCandCount points down to <= MAX_CONTACTS maximizing spatial spread & depth.
function reduceManifold(
  boxX: f64, boxY: f64, boxZ: f64,
  boxRotPtr: usize,
  nxLocal: f64, nyLocal: f64, nzLocal: f64
): void {
  // Transform normal to world
  mat3MulVec(boxRotPtr, nxLocal, nyLocal, nzLocal, BUF_TMP_VEC);
  store<f64>(MANIFOLD_BUF + 0, load<f64>(BUF_TMP_VEC + 0));
  store<f64>(MANIFOLD_BUF + 8, load<f64>(BUF_TMP_VEC + 8));
  store<f64>(MANIFOLD_BUF + 16, load<f64>(BUF_TMP_VEC + 16));

  if (gCandCount <= 0) {
    store<f64>(MANIFOLD_BUF + 24, 0.0);
    store<i32>(MANIFOLD_BUF + 32, 0);
    return;
  }

  let selected: i32 = 0;
  let usedMask: i32 = 0;

  if (gCandCount <= MAX_CONTACTS) {
    for (let i: i32 = 0; i < gCandCount; i++) {
      const src: usize = BUF_CANDS + <usize>(i << 5);
      const px = load<f64>(src + 0);
      const py = load<f64>(src + 8);
      const pz = load<f64>(src + 16);
      const depth = load<f64>(src + 24);
      mat3MulVec(boxRotPtr, px, py, pz, BUF_TMP_VEC);
      const dst: usize = MANIFOLD_BUF + 40 + <usize>(selected << 5);
      store<f64>(dst + 0, boxX + load<f64>(BUF_TMP_VEC + 0));
      store<f64>(dst + 8, boxY + load<f64>(BUF_TMP_VEC + 8));
      store<f64>(dst + 16, boxZ + load<f64>(BUF_TMP_VEC + 16));
      store<f64>(dst + 24, depth);
      selected++;
    }
  } else {
    // Greedy farthest-point manifold reduction starting from deepest point
    let bestIdx: i32 = 0;
    let bestD: f64 = -1.0;
    for (let i: i32 = 0; i < gCandCount; i++) {
      const d = load<f64>(BUF_CANDS + <usize>(i << 5) + 24);
      if (d > bestD) {
        bestD = d;
        bestIdx = i;
      }
    }

    while (selected < MAX_CONTACTS) {
      usedMask |= (1 << bestIdx);
      const src: usize = BUF_CANDS + <usize>(bestIdx << 5);
      const px = load<f64>(src + 0);
      const py = load<f64>(src + 8);
      const pz = load<f64>(src + 16);
      const depth = load<f64>(src + 24);

      mat3MulVec(boxRotPtr, px, py, pz, BUF_TMP_VEC);
      const dst: usize = MANIFOLD_BUF + 40 + <usize>(selected << 5);
      store<f64>(dst + 0, boxX + load<f64>(BUF_TMP_VEC + 0));
      store<f64>(dst + 8, boxY + load<f64>(BUF_TMP_VEC + 8));
      store<f64>(dst + 16, boxZ + load<f64>(BUF_TMP_VEC + 16));
      store<f64>(dst + 24, depth);
      selected++;

      if (selected >= MAX_CONTACTS) break;

      // Pick remaining candidate maximizing min squared distance to already selected
      let nextIdx: i32 = -1;
      let nextScore: f64 = -1.0;
      for (let i: i32 = 0; i < gCandCount; i++) {
        if ((usedMask & (1 << i)) != 0) continue;
        const cOff: usize = BUF_CANDS + <usize>(i << 5);
        const cx = load<f64>(cOff + 0);
        const cy = load<f64>(cOff + 8);
        const cz = load<f64>(cOff + 16);

        let minDist2: f64 = 1e30;
        for (let j: i32 = 0; j < gCandCount; j++) {
          if ((usedMask & (1 << j)) == 0) continue;
          const sOff: usize = BUF_CANDS + <usize>(j << 5);
          const ddx = cx - load<f64>(sOff + 0);
          const ddy = cy - load<f64>(sOff + 8);
          const ddz = cz - load<f64>(sOff + 16);
          const d2 = ddx * ddx + ddy * ddy + ddz * ddz;
          if (d2 < minDist2) minDist2 = d2;
        }
        if (minDist2 > nextScore) {
          nextScore = minDist2;
          nextIdx = i;
        }
      }
      if (nextIdx < 0) break;
      bestIdx = nextIdx;
    }
  }

  let maxD: f64 = 0.0;
  for (let i: i32 = 0; i < selected; i++) {
    const d = load<f64>(MANIFOLD_BUF + 40 + <usize>(i << 5) + 24);
    if (d > maxD) maxD = d;
  }
  store<f64>(MANIFOLD_BUF + 24, maxD);
  store<i32>(MANIFOLD_BUF + 32, selected);
}

// Main entry: analytic cylinder vs OBB contact manifold generator.
// Returns number of contact points in MANIFOLD_BUF (0 if separated).
export function collideCylinderOBB(
  cylX: f64, cylY: f64, cylZ: f64,
  axisX: f64, axisY: f64, axisZ: f64,
  cylR: f64, cylH: f64,
  boxX: f64, boxY: f64, boxZ: f64,
  boxRotPtr: usize,
  hx: f64, hy: f64, hz: f64
): i32 {
  gCandCount = 0;
  store<i32>(MANIFOLD_BUF + 32, 0);
  store<f64>(MANIFOLD_BUF + 24, 0.0);

  // Transform cylinder center & axis into OBB local frame
  mat3TMulVec(boxRotPtr, cylX - boxX, cylY - boxY, cylZ - boxZ, BUF_C_LOCAL);
  mat3TMulVec(boxRotPtr, axisX, axisY, axisZ, BUF_D_LOCAL);

  const cx = load<f64>(BUF_C_LOCAL + 0);
  const cy = load<f64>(BUF_C_LOCAL + 8);
  const cz = load<f64>(BUF_C_LOCAL + 16);

  let dx = load<f64>(BUF_D_LOCAL + 0);
  let dy = load<f64>(BUF_D_LOCAL + 8);
  let dz = load<f64>(BUF_D_LOCAL + 16);
  const dLen = v3Len(dx, dy, dz);
  if (dLen > EPSILON) {
    dx /= dLen;
    dy /= dLen;
    dz /= dLen;
  } else {
    dx = 0.0;
    dy = 1.0;
    dz = 0.0;
  }

  let bestPen: f64 = 1e30;
  let bestNx: f64 = 0.0;
  let bestNy: f64 = 1.0;
  let bestNz: f64 = 0.0;
  let bestKind: i32 = 0; // 0 = box face, 1 = cyl cap, 2 = edge/cross

  // 1. OBB face axes (e0, e1, e2)
  for (let i: i32 = 0; i < 3; i++) {
    const ax = i == 0 ? 1.0 : 0.0;
    const ay = i == 1 ? 1.0 : 0.0;
    const az = i == 2 ? 1.0 : 0.0;
    const pen = evalSatAxis(ax, ay, az, cx, cy, cz, dx, dy, dz, hx, hy, hz, cylR, cylH);
    if (pen < 0.0) return 0;
    if (pen < bestPen) {
      bestPen = pen;
      bestNx = ax; bestNy = ay; bestNz = az;
      bestKind = 0;
    }
  }

  // 2. Cylinder axis
  {
    const pen = evalSatAxis(dx, dy, dz, cx, cy, cz, dx, dy, dz, hx, hy, hz, cylR, cylH);
    if (pen < 0.0) return 0;
    if (pen + 1e-5 < bestPen) {
      bestPen = pen;
      bestNx = dx; bestNy = dy; bestNz = dz;
      bestKind = 1;
    }
  }

  // 3. Cross-product axes d x e_i
  for (let i: i32 = 0; i < 3; i++) {
    const ex = i == 0 ? 1.0 : 0.0;
    const ey = i == 1 ? 1.0 : 0.0;
    const ez = i == 2 ? 1.0 : 0.0;
    const kx = dy * ez - dz * ey;
    const ky = dz * ex - dx * ez;
    const kz = dx * ey - dy * ex;
    const kl = v3Len(kx, ky, kz);
    if (kl > 1e-6) {
      const nx = kx / kl;
      const ny = ky / kl;
      const nz = kz / kl;
      const pen = evalSatAxis(nx, ny, nz, cx, cy, cz, dx, dy, dz, hx, hy, hz, cylR, cylH);
      if (pen < 0.0) return 0;
      if (pen + 2e-4 < bestPen) {
        bestPen = pen;
        bestNx = nx; bestNy = ny; bestNz = nz;
        bestKind = 2;
      }
    }
  }

  // 4. Voronoi region closest-point axes (cylinder axis segment to OBB clamped point & 12 edges)
  {
    // Sample closest point on box to cylinder center and axis endpoints
    for (let s: i32 = -1; s <= 1; s++) {
      const px = cx + <f64>s * cylH * dx;
      const py = cy + <f64>s * cylH * dy;
      const pz = cz + <f64>s * cylH * dz;
      const qx = clampF64(px, -hx, hx);
      const qy = clampF64(py, -hy, hy);
      const qz = clampF64(pz, -hz, hz);
      const vx = px - qx;
      const vy = py - qy;
      const vz = pz - qz;
      const vl = v3Len(vx, vy, vz);
      if (vl > 1e-7) {
        const nx = vx / vl;
        const ny = vy / vl;
        const nz = vz / vl;
        const pen = evalSatAxis(nx, ny, nz, cx, cy, cz, dx, dy, dz, hx, hy, hz, cylR, cylH);
        if (pen < 0.0) return 0;
        if (pen + 2e-4 < bestPen) {
          bestPen = pen;
          bestNx = nx; bestNy = ny; bestNz = nz;
          bestKind = 2;
        }
      }
    }

    // 12 OBB edges vs cylinder axis segment
    for (let axis: i32 = 0; axis < 3; axis++) {
      const uAxis = (axis + 1) % 3;
      const vAxis = (axis + 2) % 3;
      const hA = getCoord(hx, hy, hz, axis);
      const hU = getCoord(hx, hy, hz, uAxis);
      const hV = getCoord(hx, hy, hz, vAxis);

      for (let su: i32 = -1; su <= 1; su += 2) {
        for (let sv: i32 = -1; sv <= 1; sv += 2) {
          let q0x: f64 = 0.0, q0y: f64 = 0.0, q0z: f64 = 0.0;
          let q1x: f64 = 0.0, q1y: f64 = 0.0, q1z: f64 = 0.0;
          const uVal = <f64>su * hU;
          const vVal = <f64>sv * hV;
          if (axis == 0) {
            q0x = -hA; q0y = uVal; q0z = vVal;
            q1x = hA;  q1y = uVal; q1z = vVal;
          } else if (axis == 1) {
            q0x = vVal; q0y = -hA; q0z = uVal;
            q1x = vVal; q1y = hA;  q1z = uVal;
          } else {
            q0x = uVal; q0y = vVal; q0z = -hA;
            q1x = uVal; q1y = vVal; q1z = hA;
          }
          const d2 = closestSegSeg(
            cx - dx * cylH, cy - dy * cylH, cz - dz * cylH,
            cx + dx * cylH, cy + dy * cylH, cz + dz * cylH,
            q0x, q0y, q0z,
            q1x, q1y, q1z
          );
          if (d2 > 1e-14) {
            const vl = Math.sqrt(d2);
            const nx = load<f64>(BUF_TMP_VEC + 0) / vl;
            const ny = load<f64>(BUF_TMP_VEC + 8) / vl;
            const nz = load<f64>(BUF_TMP_VEC + 16) / vl;
            const pen = evalSatAxis(nx, ny, nz, cx, cy, cz, dx, dy, dz, hx, hy, hz, cylR, cylH);
            if (pen < 0.0) return 0;
            if (pen + 2e-4 < bestPen) {
              bestPen = pen;
              bestNx = nx; bestNy = ny; bestNz = nz;
              bestKind = 2;
            }
          }
        }
      }
    }
  }

  // Orient normal from box toward cylinder
  if (v3Dot(cx, cy, cz, bestNx, bestNy, bestNz) < 0.0) {
    bestNx = -bestNx;
    bestNy = -bestNy;
    bestNz = -bestNz;
  }

  store<f64>(BUF_BEST_N + 0, bestNx);
  store<f64>(BUF_BEST_N + 8, bestNy);
  store<f64>(BUF_BEST_N + 16, bestNz);

  // Determine dominant OBB face for cap-face vs side-barrel manifold generation
  const ax = absF64(bestNx);
  const ay = absF64(bestNy);
  const az = absF64(bestNz);
  let faceAxis: i32 = 0;
  if (ay > ax && ay >= az) faceAxis = 1;
  else if (az > ax && az > ay) faceAxis = 2;
  const faceSign: f64 = getCoord(bestNx, bestNy, bestNz, faceAxis) >= 0.0 ? 1.0 : -1.0;

  const dAlign = absF64(v3Dot(dx, dy, dz, bestNx, bestNy, bestNz));
  if (bestKind == 1 || dAlign > 0.72) {
    generateCapFaceManifold(
      cx, cy, cz,
      dx, dy, dz,
      hx, hy, hz,
      cylR, cylH,
      faceAxis, faceSign,
      bestNx, bestNy, bestNz
    );
  } else {
    generateSideManifold(
      cx, cy, cz,
      dx, dy, dz,
      hx, hy, hz,
      cylR, cylH,
      bestNx, bestNy, bestNz
    );
  }

  // Fallback witness point if clipping yielded 0 points despite positive SAT overlap
  if (gCandCount == 0) {
    const radX = -bestNx + v3Dot(bestNx, bestNy, bestNz, dx, dy, dz) * dx;
    const radY = -bestNy + v3Dot(bestNx, bestNy, bestNz, dx, dy, dz) * dy;
    const radZ = -bestNz + v3Dot(bestNx, bestNy, bestNz, dx, dy, dz) * dz;
    const rl = v3Len(radX, radY, radZ);
    const inv = rl > EPSILON ? cylR / rl : 0.0;
    const cSign: f64 = v3Dot(dx, dy, dz, bestNx, bestNy, bestNz) > 0.0 ? -1.0 : 1.0;
    const px = cx + cSign * cylH * dx + radX * inv;
    const py = cy + cSign * cylH * dy + radY * inv;
    const pz = cz + cSign * cylH * dz + radZ * inv;
    addCandidate(px, py, pz, bestPen);
  }

  reduceManifold(boxX, boxY, boxZ, boxRotPtr, bestNx, bestNy, bestNz);
  return manifoldCount();
}
