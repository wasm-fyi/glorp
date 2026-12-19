import { quatInvRotateVec, quatRotateVec, dot3, lenSq3 } from "./math3d";

// Convex hull layout in linear memory:
// Each hull has MAX_VERTS = 16 vertices, each 16 bytes (x, y, z, 0.0) = 256 bytes,
// preceded by a 16-byte header: [numVerts: i32, rMax: f32, margin: f32, pad: f32]
// Total hull stride = 272 bytes.
export const MAX_HULL_VERTS: i32 = 16;
export const HULL_HEADER_BYTES: usize = 16;
export const HULL_STRIDE: i32 = 272;

// Scratch buffers for GJK simplex and support calculations (static, 16-byte aligned)
const SCRATCH_LOCAL_DIR: usize = memory.data(16);
const SCRATCH_WORLD_PT: usize = memory.data(16);

// Simplex holds up to 4 Minkowski difference points w_i = sA_i - sB_i, plus witness points a_i, b_i
// Each slot i in [0..3]: w (16B), a (16B), b (16B) = 48B * 4 = 192B
const SIMPLEX_W: usize = memory.data(64);
const SIMPLEX_A: usize = memory.data(64);
const SIMPLEX_B: usize = memory.data(64);

// Output struct written to GJK_RESULT (64 bytes):
// [0..12]:  witnessA (x, y, z)
// [16..28]: witnessB (x, y, z)
// [32..44]: normalAB (x, y, z) unit vector pointing from A toward B
// [48]:     distance (f32) (>= 0 if separated, 0 if overlapping)
// [52]:     iterations (i32)
// [56]:     separated (i32: 1 if separated, 0 if overlapping)
export const GJK_RESULT: usize = memory.data(64);

// SIMD128 support vertex search in local space, then transformed to world space.
// Writes world support point (x, y, z, 0) to outWorldPtr.
function supportWorld(
  hullPtr: usize,
  posPtr: usize,
  quatPtr: usize,
  dirX: f32, dirY: f32, dirZ: f32,
  outWorldPtr: usize
): void {
  // Transform search direction into hull's local space
  quatInvRotateVec(quatPtr, dirX, dirY, dirZ, SCRATCH_LOCAL_DIR);
  const ldir = v128.load(SCRATCH_LOCAL_DIR);
  const nVerts = load<i32>(hullPtr);
  const vertsBase = hullPtr + HULL_HEADER_BYTES;

  let bestIdx: i32 = 0;
  let bestDot: f32 = -1e30;

  for (let i: i32 = 0; i < nVerts; i++) {
    const vp = vertsBase + (<usize>i << 4);
    const vv = v128.load(vp);
    const prod = f32x4.mul(vv, ldir);
    const d = f32x4.extract_lane(prod, 0) +
              f32x4.extract_lane(prod, 1) +
              f32x4.extract_lane(prod, 2);
    if (d > bestDot) {
      bestDot = d;
      bestIdx = i;
    }
  }

  const bestPtr = vertsBase + (<usize>bestIdx << 4);
  const lx = load<f32>(bestPtr);
  const ly = load<f32>(bestPtr + 4);
  const lz = load<f32>(bestPtr + 8);

  quatRotateVec(quatPtr, lx, ly, lz, SCRATCH_WORLD_PT);
  const rotV = v128.load(SCRATCH_WORLD_PT);
  const posV = v128.load(posPtr);
  v128.store(outWorldPtr, f32x4.add(rotV, posV));
}

@inline
function copySlot(dstIdx: i32, srcIdx: i32): void {
  const dstOff = <usize>dstIdx << 4;
  const srcOff = <usize>srcIdx << 4;
  v128.store(SIMPLEX_W + dstOff, v128.load(SIMPLEX_W + srcOff));
  v128.store(SIMPLEX_A + dstOff, v128.load(SIMPLEX_A + srcOff));
  v128.store(SIMPLEX_B + dstOff, v128.load(SIMPLEX_B + srcOff));
}

@inline
function setWitnessBlend1(idx: i32): void {
  const off = <usize>idx << 4;
  v128.store(GJK_RESULT,      v128.load(SIMPLEX_A + off));
  v128.store(GJK_RESULT + 16, v128.load(SIMPLEX_B + off));
}

@inline
function setWitnessBlend2(i0: i32, i1: i32, u: f32, v: f32): void {
  const o0 = <usize>i0 << 4;
  const o1 = <usize>i1 << 4;
  const su = f32x4.splat(u);
  const sv = f32x4.splat(v);
  const pA = f32x4.add(f32x4.mul(v128.load(SIMPLEX_A + o0), su), f32x4.mul(v128.load(SIMPLEX_A + o1), sv));
  const pB = f32x4.add(f32x4.mul(v128.load(SIMPLEX_B + o0), su), f32x4.mul(v128.load(SIMPLEX_B + o1), sv));
  v128.store(GJK_RESULT, pA);
  v128.store(GJK_RESULT + 16, pB);
}

@inline
function setWitnessBlend3(i0: i32, i1: i32, i2: i32, u: f32, v: f32, w: f32): void {
  const o0 = <usize>i0 << 4;
  const o1 = <usize>i1 << 4;
  const o2 = <usize>i2 << 4;
  const su = f32x4.splat(u);
  const sv = f32x4.splat(v);
  const sw = f32x4.splat(w);
  const pA = f32x4.add(
    f32x4.add(f32x4.mul(v128.load(SIMPLEX_A + o0), su), f32x4.mul(v128.load(SIMPLEX_A + o1), sv)),
    f32x4.mul(v128.load(SIMPLEX_A + o2), sw)
  );
  const pB = f32x4.add(
    f32x4.add(f32x4.mul(v128.load(SIMPLEX_B + o0), su), f32x4.mul(v128.load(SIMPLEX_B + o1), sv)),
    f32x4.mul(v128.load(SIMPLEX_B + o2), sw)
  );
  v128.store(GJK_RESULT, pA);
  v128.store(GJK_RESULT + 16, pB);
}

// Finds closest point on simplex (size 1..4) to the origin (in Minkowski difference A - B),
// reduces the simplex to the minimum supporting subset, updates witness points in GJK_RESULT,
// and returns the new simplex size (0 means origin is strictly inside tetrahedron).
function closestOriginOnSimplex(size: i32, outClosestPtr: usize): i32 {
  if (size == 1) {
    v128.store(outClosestPtr, v128.load(SIMPLEX_W));
    setWitnessBlend1(0);
    return 1;
  }

  if (size == 2) {
    // Segment [A=0, B=1]
    const ax = load<f32>(SIMPLEX_W);
    const ay = load<f32>(SIMPLEX_W + 4);
    const az = load<f32>(SIMPLEX_W + 8);
    const bx = load<f32>(SIMPLEX_W + 16);
    const by = load<f32>(SIMPLEX_W + 20);
    const bz = load<f32>(SIMPLEX_W + 24);
    const abx = bx - ax;
    const aby = by - ay;
    const abz = bz - az;
    const abLenSq = lenSq3(abx, aby, abz);
    if (abLenSq < 1e-14) {
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }
    let t = -dot3(ax, ay, az, abx, aby, abz) / abLenSq;
    if (t <= 0.0) {
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }
    if (t >= 1.0) {
      copySlot(0, 1);
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }
    store<f32>(outClosestPtr,     ax + t * abx);
    store<f32>(outClosestPtr + 4, ay + t * aby);
    store<f32>(outClosestPtr + 8, az + t * abz);
    setWitnessBlend2(0, 1, 1.0 - t, t);
    return 2;
  }

  if (size == 3) {
    // Triangle [A=0, B=1, C=2] (Ericson Voronoi region test)
    const ax = load<f32>(SIMPLEX_W);      const ay = load<f32>(SIMPLEX_W + 4);  const az = load<f32>(SIMPLEX_W + 8);
    const bx = load<f32>(SIMPLEX_W + 16); const by = load<f32>(SIMPLEX_W + 20); const bz = load<f32>(SIMPLEX_W + 24);
    const cx = load<f32>(SIMPLEX_W + 32); const cy = load<f32>(SIMPLEX_W + 36); const cz = load<f32>(SIMPLEX_W + 40);

    const abx = bx - ax; const aby = by - ay; const abz = bz - az;
    const acx = cx - ax; const acy = cy - ay; const acz = cz - az;
    const apx = -ax;     const apy = -ay;     const apz = -az;

    const d1 = dot3(abx, aby, abz, apx, apy, apz);
    const d2 = dot3(acx, acy, acz, apx, apy, apz);
    if (d1 <= 0.0 && d2 <= 0.0) {
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }

    const bpx = -bx; const bpy = -by; const bpz = -bz;
    const d3 = dot3(abx, aby, abz, bpx, bpy, bpz);
    const d4 = dot3(acx, acy, acz, bpx, bpy, bpz);
    if (d3 >= 0.0 && d4 <= d3) {
      copySlot(0, 1);
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }

    const vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
      const v = d1 / (d1 - d3);
      store<f32>(outClosestPtr,     ax + v * abx);
      store<f32>(outClosestPtr + 4, ay + v * aby);
      store<f32>(outClosestPtr + 8, az + v * abz);
      setWitnessBlend2(0, 1, 1.0 - v, v);
      return 2;
    }

    const cpx = -cx; const cpy = -cy; const cpz = -cz;
    const d5 = dot3(abx, aby, abz, cpx, cpy, cpz);
    const d6 = dot3(acx, acy, acz, cpx, cpy, cpz);
    if (d6 >= 0.0 && d5 <= d6) {
      copySlot(0, 2);
      v128.store(outClosestPtr, v128.load(SIMPLEX_W));
      setWitnessBlend1(0);
      return 1;
    }

    const vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
      const w = d2 / (d2 - d6);
      copySlot(1, 2);
      store<f32>(outClosestPtr,     ax + w * acx);
      store<f32>(outClosestPtr + 4, ay + w * acy);
      store<f32>(outClosestPtr + 8, az + w * acz);
      setWitnessBlend2(0, 1, 1.0 - w, w);
      return 2;
    }

    const va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
      const w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
      copySlot(0, 1);
      copySlot(1, 2);
      store<f32>(outClosestPtr,     bx + w * (cx - bx));
      store<f32>(outClosestPtr + 4, by + w * (cy - by));
      store<f32>(outClosestPtr + 8, bz + w * (cz - bz));
      setWitnessBlend2(0, 1, 1.0 - w, w);
      return 2;
    }

    const denom: f32 = <f32>1.0 / (va + vb + vc);
    const v: f32 = vb * denom;
    const w: f32 = vc * denom;
    const u: f32 = <f32>1.0 - v - w;
    store<f32>(outClosestPtr,     ax + abx * v + acx * w);
    store<f32>(outClosestPtr + 4, ay + aby * v + acy * w);
    store<f32>(outClosestPtr + 8, az + abz * v + acz * w);
    setWitnessBlend3(0, 1, 2, u, v, w);
    return 3;
  }

  // Size == 4: Tetrahedron [A=0, B=1, C=2, D=3]
  // Check the 4 triangular faces to find which outside face is closest to origin.
  const ax = load<f32>(SIMPLEX_W);      const ay = load<f32>(SIMPLEX_W + 4);  const az = load<f32>(SIMPLEX_W + 8);
  const bx = load<f32>(SIMPLEX_W + 16); const by = load<f32>(SIMPLEX_W + 20); const bz = load<f32>(SIMPLEX_W + 24);
  const cx = load<f32>(SIMPLEX_W + 32); const cy = load<f32>(SIMPLEX_W + 36); const cz = load<f32>(SIMPLEX_W + 40);
  const dx = load<f32>(SIMPLEX_W + 48); const dy = load<f32>(SIMPLEX_W + 52); const dz = load<f32>(SIMPLEX_W + 56);

  // Face normals oriented outward relative to opposite vertex
  // Let's test each of the 4 faces by calling triangle logic on best face if origin is on outside
  let bestDistSq: f32 = 1e30;
  let bestFace: i32 = -1;

  // Helper: signed check if origin is on outside of triangle (p0, p1, p2) opposite to opp
  // Face 0: (0, 1, 2) opp 3
  // Face 1: (0, 2, 3) opp 1
  // Face 2: (0, 3, 1) opp 2
  // Face 3: (1, 3, 2) opp 0
  for (let f: i32 = 0; f < 4; f++) {
    let i0: i32 = 0; let i1: i32 = 1; let i2: i32 = 2; let iOpp: i32 = 3;
    if (f == 1) { i0 = 0; i1 = 2; i2 = 3; iOpp = 1; }
    else if (f == 2) { i0 = 0; i1 = 3; i2 = 1; iOpp = 2; }
    else if (f == 3) { i0 = 1; i1 = 3; i2 = 2; iOpp = 0; }

    const o0 = <usize>i0 << 4;
    const o1 = <usize>i1 << 4;
    const o2 = <usize>i2 << 4;
    const oo = <usize>iOpp << 4;

    const p0x = load<f32>(SIMPLEX_W + o0); const p0y = load<f32>(SIMPLEX_W + o0 + 4); const p0z = load<f32>(SIMPLEX_W + o0 + 8);
    const p1x = load<f32>(SIMPLEX_W + o1); const p1y = load<f32>(SIMPLEX_W + o1 + 4); const p1z = load<f32>(SIMPLEX_W + o1 + 8);
    const p2x = load<f32>(SIMPLEX_W + o2); const p2y = load<f32>(SIMPLEX_W + o2 + 4); const p2z = load<f32>(SIMPLEX_W + o2 + 8);
    const opx = load<f32>(SIMPLEX_W + oo); const opy = load<f32>(SIMPLEX_W + oo + 4); const opz = load<f32>(SIMPLEX_W + oo + 8);

    const e1x = p1x - p0x; const e1y = p1y - p0y; const e1z = p1z - p0z;
    const e2x = p2x - p0x; const e2y = p2y - p0y; const e2z = p2z - p0z;
    let nx = e1y * e2z - e1z * e2y;
    let ny = e1z * e2x - e1x * e2z;
    let nz = e1x * e2y - e1y * e2x;

    // Ensure normal points away from opposite vertex
    if (dot3(nx, ny, nz, opx - p0x, opy - p0y, opz - p0z) > 0.0) {
      nx = -nx; ny = -ny; nz = -nz;
    }

    // Origin is outside face iff dot(n, -p0) > 0
    const side = dot3(nx, ny, nz, -p0x, -p0y, -p0z);
    if (side > 0.0) {
      const nLenSq = lenSq3(nx, ny, nz);
      if (nLenSq > 1e-14) {
        const dSq = (side * side) / nLenSq;
        if (dSq < bestDistSq) {
          bestDistSq = dSq;
          bestFace = f;
        }
      } else {
        bestFace = f;
        bestDistSq = 0.0;
      }
    }
  }

  if (bestFace < 0) {
    // Origin is inside the tetrahedron -> overlap!
    store<f32>(outClosestPtr, 0.0);
    store<f32>(outClosestPtr + 4, 0.0);
    store<f32>(outClosestPtr + 8, 0.0);
    return 0;
  }

  // Reorder bestFace to [0, 1, 2] (using slot 3 temporarily? Careful: reorder cleanly)
  // Save face into scratch or reorder via unused slot? Wait: if bestFace == 1 -> (0,2,3), copy 2->1, 3->2.
  if (bestFace == 1) {
    copySlot(1, 2);
    copySlot(2, 3);
  } else if (bestFace == 2) {
    copySlot(2, 1);
    copySlot(1, 3);
  } else if (bestFace == 3) {
    copySlot(0, 1);
    copySlot(1, 3);
  }
  return closestOriginOnSimplex(3, outClosestPtr);
}

const SCRATCH_SA: usize = memory.data(16);
const SCRATCH_SB: usize = memory.data(16);
const SCRATCH_V: usize = memory.data(16);

// GJK minimum distance between posed convex hulls A and B.
// Writes GJK_RESULT (witnessA, witnessB, normalAB, distance, iterations, separated).
// Returns distance (0.0 if overlapping).
export function gjkClosestPoints(
  hullA: usize, posA: usize, quatA: usize,
  hullB: usize, posB: usize, quatB: usize
): f32 {
  // Initial separating vector guess: centerB - centerA (or +X if coincident)
  let vx: f32 = load<f32>(posA) - load<f32>(posB);
  let vy: f32 = load<f32>(posA + 4) - load<f32>(posB + 4);
  let vz: f32 = load<f32>(posA + 8) - load<f32>(posB + 8);
  if (lenSq3(vx, vy, vz) < 1e-10) {
    vx = 1.0; vy = 0.0; vz = 0.0;
  }

  let simplexSize: i32 = 0;
  let distSq: f32 = 1e30;
  let iter: i32 = 0;
  const maxIter: i32 = 32;

  for (iter = 0; iter < maxIter; iter++) {
    // Support on Minkowski difference A - B in direction -v
    const dirX = -vx;
    const dirY = -vy;
    const dirZ = -vz;

    supportWorld(hullA, posA, quatA, dirX, dirY, dirZ, SCRATCH_SA);
    supportWorld(hullB, posB, quatB, -dirX, -dirY, -dirZ, SCRATCH_SB);

    const wx = load<f32>(SCRATCH_SA)     - load<f32>(SCRATCH_SB);
    const wy = load<f32>(SCRATCH_SA + 4) - load<f32>(SCRATCH_SB + 4);
    const wz = load<f32>(SCRATCH_SA + 8) - load<f32>(SCRATCH_SB + 8);

    // Check convergence: dot(v, w) >= distSq - eps * distSq (when simplexSize > 0)
    const vw = dot3(vx, vy, vz, wx, wy, wz);
    if (simplexSize > 0 && (distSq - vw) <= 1e-5 * distSq + 1e-9) {
      break;
    }

    // Duplicate check against existing simplex vertices
    let dup = false;
    for (let k: i32 = 0; k < simplexSize; k++) {
      const off = <usize>k << 4;
      const dx = wx - load<f32>(SIMPLEX_W + off);
      const dy = wy - load<f32>(SIMPLEX_W + off + 4);
      const dz = wz - load<f32>(SIMPLEX_W + off + 8);
      if (lenSq3(dx, dy, dz) < 1e-11) {
        dup = true;
        break;
      }
    }
    if (dup) break;

    const slotOff = <usize>simplexSize << 4;
    store<f32>(SIMPLEX_W + slotOff, wx);
    store<f32>(SIMPLEX_W + slotOff + 4, wy);
    store<f32>(SIMPLEX_W + slotOff + 8, wz);
    store<f32>(SIMPLEX_W + slotOff + 12, 0.0);
    v128.store(SIMPLEX_A + slotOff, v128.load(SCRATCH_SA));
    v128.store(SIMPLEX_B + slotOff, v128.load(SCRATCH_SB));
    simplexSize++;

    simplexSize = closestOriginOnSimplex(simplexSize, SCRATCH_V);
    vx = load<f32>(SCRATCH_V);
    vy = load<f32>(SCRATCH_V + 4);
    vz = load<f32>(SCRATCH_V + 8);

    if (simplexSize == 0) {
      // Overlapping
      store<f32>(GJK_RESULT + 32, 0.0);
      store<f32>(GJK_RESULT + 36, 1.0);
      store<f32>(GJK_RESULT + 40, 0.0);
      store<f32>(GJK_RESULT + 48, 0.0);
      store<i32>(GJK_RESULT + 52, iter + 1);
      store<i32>(GJK_RESULT + 56, 0);
      return 0.0;
    }

    distSq = lenSq3(vx, vy, vz);
    if (distSq < 1e-10) {
      store<f32>(GJK_RESULT + 32, 0.0);
      store<f32>(GJK_RESULT + 36, 1.0);
      store<f32>(GJK_RESULT + 40, 0.0);
      store<f32>(GJK_RESULT + 48, 0.0);
      store<i32>(GJK_RESULT + 52, iter + 1);
      store<i32>(GJK_RESULT + 56, 0);
      return 0.0;
    }
  }

  const dist = Mathf.sqrt(distSq);
  // v = closest point on A - B to origin, so pA - pB = v -> normal from A to B is -v / dist
  const invD: f32 = dist > 1e-10 ? (-1.0 / dist) : 0.0;
  store<f32>(GJK_RESULT + 32, vx * invD);
  store<f32>(GJK_RESULT + 36, vy * invD);
  store<f32>(GJK_RESULT + 40, vz * invD);
  store<f32>(GJK_RESULT + 48, dist);
  store<i32>(GJK_RESULT + 52, iter);
  store<i32>(GJK_RESULT + 56, 1);
  return dist;
}
