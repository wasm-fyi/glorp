// Moller-Trumbore barycentric ray-triangle intersection over unindexed 3D triangle soup

const MAX_TRIS: i32 = 512;
const MAX_RAYS: i32 = 256;

// Unindexed triangle soup: 9 f32s per triangle (v0x,v0y,v0z, v1x,v1y,v1z, v2x,v2y,v2z)
const triBufPtr: usize = memory.data(512 * 9 * 4);
// Ray origin/dir pairs: 6 f32s per ray (ox,oy,oz, dx,dy,dz)
const rayBufPtr: usize = memory.data(256 * 6 * 4);

let numTris: i32 = 0;
let numRays: i32 = 0;

@inline function pushTri(
  ax: f32, ay: f32, az: f32,
  bx: f32, by: f32, bz: f32,
  cx: f32, cy: f32, cz: f32
): void {
  if (numTris >= MAX_TRIS) return;
  const base = triBufPtr + (<usize>(numTris * 9) << 2);
  store<f32>(base + 0, ax);  store<f32>(base + 4, ay);  store<f32>(base + 8, az);
  store<f32>(base + 12, bx); store<f32>(base + 16, by); store<f32>(base + 20, bz);
  store<f32>(base + 24, cx); store<f32>(base + 28, cy); store<f32>(base + 32, cz);
  numTris++;
}

@inline function pushRay(
  ox: f32, oy: f32, oz: f32,
  dx: f32, dy: f32, dz: f32
): void {
  if (numRays >= MAX_RAYS) return;
  const len = Mathf.sqrt(dx * dx + dy * dy + dz * dz);
  const inv = len > 1e-8 ? (<f32>1.0 / len) : <f32>0.0;
  const base = rayBufPtr + (<usize>(numRays * 6) << 2);
  store<f32>(base + 0, ox); store<f32>(base + 4, oy); store<f32>(base + 8, oz);
  store<f32>(base + 12, dx * inv); store<f32>(base + 16, dy * inv); store<f32>(base + 20, dz * inv);
  numRays++;
}

function emitOctTri(
  cx: f32, cy: f32, cz: f32, r: f32,
  sx: f32, sy: f32, sz: f32, n: i32,
  i0: i32, j0: i32, i1: i32, j1: i32, i2: i32, j2: i32,
  flip: bool
): void {
  const u0 = <f32>i0 / <f32>n; const v0 = <f32>j0 / <f32>n; const w0 = <f32>1.0 - u0 - v0;
  const u1 = <f32>i1 / <f32>n; const v1 = <f32>j1 / <f32>n; const w1 = <f32>1.0 - u1 - v1;
  const u2 = <f32>i2 / <f32>n; const v2 = <f32>j2 / <f32>n; const w2 = <f32>1.0 - u2 - v2;

  let ax = u0 * sx; let ay = w0 * sy; let az = v0 * sz;
  const la = Mathf.sqrt(ax * ax + ay * ay + az * az);
  ax = cx + (ax / la) * r; ay = cy + (ay / la) * r; az = cz + (az / la) * r;

  let bx = u1 * sx; let by = w1 * sy; let bz = v1 * sz;
  const lb = Mathf.sqrt(bx * bx + by * by + bz * bz);
  bx = cx + (bx / lb) * r; by = cy + (by / lb) * r; bz = cz + (bz / lb) * r;

  let ccx = u2 * sx; let ccy = w2 * sy; let ccz = v2 * sz;
  const lc = Mathf.sqrt(ccx * ccx + ccy * ccy + ccz * ccz);
  ccx = cx + (ccx / lc) * r; ccy = cy + (ccy / lc) * r; ccz = cz + (ccz / lc) * r;

  if (flip) {
    pushTri(ax, ay, az, ccx, ccy, ccz, bx, by, bz);
  } else {
    pushTri(ax, ay, az, bx, by, bz, ccx, ccy, ccz);
  }
}

function buildTerrainPatch(gridN: i32): void {
  for (let iz = 0; iz < gridN; iz++) {
    for (let ix = 0; ix < gridN; ix++) {
      const x0 = (<f32>ix / <f32>gridN - <f32>0.5) * <f32>10.0;
      const x1 = (<f32>(ix + 1) / <f32>gridN - <f32>0.5) * <f32>10.0;
      const z0 = (<f32>iz / <f32>gridN - <f32>0.5) * <f32>10.0;
      const z1 = (<f32>(iz + 1) / <f32>gridN - <f32>0.5) * <f32>10.0;

      const y00 = <f32>-1.8 + <f32>0.45 * Mathf.sin(x0 * <f32>0.8) * Mathf.cos(z0 * <f32>0.8);
      const y10 = <f32>-1.8 + <f32>0.45 * Mathf.sin(x1 * <f32>0.8) * Mathf.cos(z0 * <f32>0.8);
      const y11 = <f32>-1.8 + <f32>0.45 * Mathf.sin(x1 * <f32>0.8) * Mathf.cos(z1 * <f32>0.8);
      const y01 = <f32>-1.8 + <f32>0.45 * Mathf.sin(x0 * <f32>0.8) * Mathf.cos(z1 * <f32>0.8);

      pushTri(x0, y00, z0, x0, y01, z1, x1, y11, z1);
      pushTri(x0, y00, z0, x1, y11, z1, x1, y10, z0);
    }
  }
}

let hitT: f32 = 0.0;
let hitU: f32 = 0.0;
let hitV: f32 = 0.0;
let hitTri: i32 = -1;

// Moller-Trumbore ray-triangle intersection (returns true on closer hit within [tMin, tMax])
function traceClosestHit(
  ox: f32, oy: f32, oz: f32,
  dx: f32, dy: f32, dz: f32,
  tMin: f32, tMax: f32,
  backfaceCull: bool
): bool {
  const EPS: f32 = <f32>1e-6;
  let bestT = tMax;
  let bestU: f32 = 0.0;
  let bestV: f32 = 0.0;
  let bestTri: i32 = -1;

  for (let i = 0; i < numTris; i++) {
    const base = triBufPtr + (<usize>(i * 9) << 2);
    const v0x = load<f32>(base + 0);  const v0y = load<f32>(base + 4);  const v0z = load<f32>(base + 8);
    const v1x = load<f32>(base + 12); const v1y = load<f32>(base + 16); const v1z = load<f32>(base + 20);
    const v2x = load<f32>(base + 24); const v2y = load<f32>(base + 28); const v2z = load<f32>(base + 32);

    const e1x = v1x - v0x; const e1y = v1y - v0y; const e1z = v1z - v0z;
    const e2x = v2x - v0x; const e2y = v2y - v0y; const e2z = v2z - v0z;

    // pvec = cross(D, e2)
    const px = dy * e2z - dz * e2y;
    const py = dz * e2x - dx * e2z;
    const pz = dx * e2y - dy * e2x;

    const det = e1x * px + e1y * py + e1z * pz;
    if (backfaceCull) {
      if (det < EPS) continue;
    } else {
      if (Mathf.abs(det) < EPS) continue;
    }

    const invDet = <f32>1.0 / det;
    const tx = ox - v0x; const ty = oy - v0y; const tz = oz - v0z;
    const u = (tx * px + ty * py + tz * pz) * invDet;
    if (u < <f32>0.0 || u > <f32>1.0) continue;

    // qvec = cross(tvec, e1)
    const qx = ty * e1z - tz * e1y;
    const qy = tz * e1x - tx * e1z;
    const qz = tx * e1y - ty * e1x;

    const v = (dx * qx + dy * qy + dz * qz) * invDet;
    if (v < <f32>0.0 || u + v > <f32>1.0) continue;

    const t = (e2x * qx + e2y * qy + e2z * qz) * invDet;
    if (t > tMin && t < bestT) {
      bestT = t;
      bestU = u;
      bestV = v;
      bestTri = i;
    }
  }

  if (bestTri >= 0) {
    hitT = bestT;
    hitU = bestU;
    hitV = bestV;
    hitTri = bestTri;
    return true;
  }
  return false;
}

function verifyBarycentricPoint(
  ox: f32, oy: f32, oz: f32,
  dx: f32, dy: f32, dz: f32,
  triIdx: i32, t: f32, u: f32, v: f32
): bool {
  const base = triBufPtr + (<usize>(triIdx * 9) << 2);
  const w = <f32>1.0 - u - v;
  const bx = w * load<f32>(base + 0) + u * load<f32>(base + 12) + v * load<f32>(base + 24);
  const by = w * load<f32>(base + 4) + u * load<f32>(base + 16) + v * load<f32>(base + 28);
  const bz = w * load<f32>(base + 8) + u * load<f32>(base + 20) + v * load<f32>(base + 32);

  const rx = ox + dx * t;
  const ry = oy + dy * t;
  const rz = oz + dz * t;

  const err = Mathf.abs(bx - rx) + Mathf.abs(by - ry) + Mathf.abs(bz - rz);
  return err < <f32>1e-2;
}

export function benchmark(): u64 {
  numTris = 0;
  numRays = 0;

  // Build scene: geodesic sphere (subdiv 4 => 8*16 = 128 tris) + 8x8 terrain (128 tris) + tilted prism (12 tris)
  // Avoid StaticArray in buildGeodesicOctahedron:
  for (let f = 0; f < 8; f++) {
    const sx = (f == 0 || f == 3 || f == 4 || f == 7) ? <f32>1.0 : <f32>-1.0;
    const sz = (f == 0 || f == 1 || f == 4 || f == 5) ? <f32>1.0 : <f32>-1.0;
    const sy = f < 4 ? <f32>1.0 : <f32>-1.0;
    const flip = (sx * sy * sz) < <f32>0.0;
    const subdiv = 4;
    for (let i = 0; i < subdiv; i++) {
      for (let j = 0; j < subdiv - i; j++) {
        emitOctTri(0.0, 0.4, 0.0, 1.65, sx, sy, sz, subdiv, i, j, i + 1, j, i, j + 1, flip);
        if (i + j + 1 < subdiv) {
          emitOctTri(0.0, 0.4, 0.0, 1.65, sx, sy, sz, subdiv, i + 1, j, i + 1, j + 1, i, j + 1, flip);
        }
      }
    }
  }
  buildTerrainPatch(8);

  // Generate 12x12 camera pinhole ray bundle + diagonal grazing rays
  const camX: f32 = 0.25;
  const camY: f32 = 1.6;
  const camZ: f32 = 6.0;
  for (let iy = 0; iy < 12; iy++) {
    const vy = (<f32>iy / <f32>11.0 - <f32>0.5) * <f32>3.6 - <f32>0.35;
    for (let ix = 0; ix < 12; ix++) {
      const vx = (<f32>ix / <f32>11.0 - <f32>0.5) * <f32>4.4;
      pushRay(camX, camY, camZ, vx, vy, <f32>-5.0);
    }
  }

  let h: u64 = 14695981039346656037;
  let primaryHits: u64 = 0;
  let shadowHits: u64 = 0;
  let twoSidedHits: u64 = 0;

  // Light direction for shadow rays
  const lx: f32 = 4.0;
  const ly: f32 = 7.0;
  const lz: f32 = 3.0;

  for (let r = 0; r < numRays; r++) {
    const base = rayBufPtr + (<usize>(r * 6) << 2);
    const ox = load<f32>(base + 0);  const oy = load<f32>(base + 4);  const oz = load<f32>(base + 8);
    const dx = load<f32>(base + 12); const dy = load<f32>(base + 16); const dz = load<f32>(base + 20);

    // 1. Backface-culled closest hit
    if (traceClosestHit(ox, oy, oz, dx, dy, dz, <f32>1e-4, <f32>100.0, true)) {
      if (!verifyBarycentricPoint(ox, oy, oz, dx, dy, dz, hitTri, hitT, hitU, hitV)) {
        return 0xDEAD0001;
      }
      primaryHits++;
      const qt: i32 = <i32>Mathf.round(hitT * <f32>10000.0);
      const qu: i32 = <i32>Mathf.round(hitU * <f32>10000.0);
      const qv: i32 = <i32>Mathf.round(hitV * <f32>10000.0);
      h = (h ^ <u64>hitTri) * 1099511628211;
      h = (h ^ <u64>qt) * 1099511628211;
      h = (h ^ <u64>qu) * 1099511628211;
      h = (h ^ <u64>qv) * 1099511628211;

      // 2. Shadow ray from hit point toward directional light
      const hx = ox + dx * hitT;
      const hy = oy + dy * hitT;
      const hz = oz + dz * hitT;
      const sdx = lx - hx; const sdy = ly - hy; const sdz = lz - hz;
      const slen = Mathf.sqrt(sdx * sdx + sdy * sdy + sdz * sdz);
      const sinv = <f32>1.0 / slen;
      if (traceClosestHit(hx, hy, hz, sdx * sinv, sdy * sinv, sdz * sinv, <f32>1e-3, slen, false)) {
        shadowHits++;
        h = (h ^ <u64>(hitTri + 1000)) * 1099511628211;
      }
    }

    // 3. Two-sided closest hit comparison
    if (traceClosestHit(ox, oy, oz, dx, dy, dz, <f32>1e-4, <f32>100.0, false)) {
      twoSidedHits++;
    }
  }

  h = (h ^ primaryHits) * 1099511628211;
  h = (h ^ shadowHits) * 1099511628211;
  h = (h ^ twoSidedHits) * 1099511628211;
  return h;
}
