import { MAX_VERTS, MeshBuffers } from "./mesh_gen";

export class CurvatureWorkspace {
  angleSum: Float64Array = new Float64Array(MAX_VERTS);
  mixedArea: Float64Array = new Float64Array(MAX_VERTS);
  lapX: Float64Array = new Float64Array(MAX_VERTS);
  lapY: Float64Array = new Float64Array(MAX_VERTS);
  lapZ: Float64Array = new Float64Array(MAX_VERTS);
  normX: Float64Array = new Float64Array(MAX_VERTS);
  normY: Float64Array = new Float64Array(MAX_VERTS);
  normZ: Float64Array = new Float64Array(MAX_VERTS);

  gaussK: Float64Array = new Float64Array(MAX_VERTS);
  meanH: Float64Array = new Float64Array(MAX_VERTS);
  k1: Float64Array = new Float64Array(MAX_VERTS);
  k2: Float64Array = new Float64Array(MAX_VERTS);
}

export class CurvatureSummary {
  totalDeficit: f64 = 0.0;
  totalArea: f64 = 0.0;
  meanGaussK: f64 = 0.0;
  meanAbsH: f64 = 0.0;
  maxK1: f64 = 0.0;
  minK2: f64 = 0.0;
}

@inline
function clampUnit(v: f64): f64 {
  if (v < -1.0) return -1.0;
  if (v > 1.0) return 1.0;
  return v;
}

export function estimateCurvature(
  m: MeshBuffers,
  ws: CurvatureWorkspace
): CurvatureSummary {
  const nv = m.nv;
  const nt = m.nt;
  const byteLen = (nv as usize) * 8;

  memory.fill(ws.angleSum.dataStart, 0, byteLen);
  memory.fill(ws.mixedArea.dataStart, 0, byteLen);
  memory.fill(ws.lapX.dataStart, 0, byteLen);
  memory.fill(ws.lapY.dataStart, 0, byteLen);
  memory.fill(ws.lapZ.dataStart, 0, byteLen);
  memory.fill(ws.normX.dataStart, 0, byteLen);
  memory.fill(ws.normY.dataStart, 0, byteLen);
  memory.fill(ws.normZ.dataStart, 0, byteLen);

  let totalMeshArea: f64 = 0.0;

  for (let t: i32 = 0; t < nt; t++) {
    const i0 = unchecked(m.t0[t]);
    const i1 = unchecked(m.t1[t]);
    const i2 = unchecked(m.t2[t]);

    const p0x = unchecked(m.vx[i0]), p0y = unchecked(m.vy[i0]), p0z = unchecked(m.vz[i0]);
    const p1x = unchecked(m.vx[i1]), p1y = unchecked(m.vy[i1]), p1z = unchecked(m.vz[i1]);
    const p2x = unchecked(m.vx[i2]), p2y = unchecked(m.vy[i2]), p2z = unchecked(m.vz[i2]);

    // Edge vectors: e01 = p1 - p0, e12 = p2 - p1, e20 = p0 - p2
    const e01x = p1x - p0x, e01y = p1y - p0y, e01z = p1z - p0z;
    const e12x = p2x - p1x, e12y = p2y - p1y, e12z = p2z - p1z;
    const e20x = p0x - p2x, e20y = p0y - p2y, e20z = p0z - p2z;

    const l01_2 = e01x * e01x + e01y * e01y + e01z * e01z;
    const l12_2 = e12x * e12x + e12y * e12y + e12z * e12z;
    const l20_2 = e20x * e20x + e20y * e20y + e20z * e20z;

    const l01 = Math.sqrt(l01_2);
    const l12 = Math.sqrt(l12_2);
    const l20 = Math.sqrt(l20_2);

    // Cross product e01 x (-e20) = 2 * area_normal
    const nx = e01y * (-e20z) - e01z * (-e20y);
    const ny = e01z * (-e20x) - e01x * (-e20z);
    const nz = e01x * (-e20y) - e01y * (-e20x);
    let dblArea = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (dblArea < 1e-14) dblArea = 1e-14;
    const area = 0.5 * dblArea;
    totalMeshArea += area;

    // Accumulate vertex normals weighted by triangle area
    ws.normX[i0] += nx; ws.normY[i0] += ny; ws.normZ[i0] += nz;
    ws.normX[i1] += nx; ws.normY[i1] += ny; ws.normZ[i1] += nz;
    ws.normX[i2] += nx; ws.normY[i2] += ny; ws.normZ[i2] += nz;

    // Dot products at corners 0, 1, 2
    const d0 = e01x * (-e20x) + e01y * (-e20y) + e01z * (-e20z);
    const d1 = (-e01x) * e12x + (-e01y) * e12y + (-e01z) * e12z;
    const d2 = (-e12x) * e20x + (-e12y) * e20y + (-e12z) * e20z;

    const ang0 = Math.acos(clampUnit(d0 / (l01 * l20 + 1e-18)));
    const ang1 = Math.acos(clampUnit(d1 / (l01 * l12 + 1e-18)));
    const ang2 = Math.acos(clampUnit(d2 / (l12 * l20 + 1e-18)));

    ws.angleSum[i0] += ang0;
    ws.angleSum[i1] += ang1;
    ws.angleSum[i2] += ang2;

    const cot0 = d0 / dblArea;
    const cot1 = d1 / dblArea;
    const cot2 = d2 / dblArea;

    // Meyer-Desbrun mixed Voronoi cell area
    if (d0 >= 0.0 && d1 >= 0.0 && d2 >= 0.0) {
      ws.mixedArea[i0] += 0.125 * (l01_2 * cot2 + l20_2 * cot1);
      ws.mixedArea[i1] += 0.125 * (l01_2 * cot2 + l12_2 * cot0);
      ws.mixedArea[i2] += 0.125 * (l12_2 * cot0 + l20_2 * cot1);
    } else if (d0 < 0.0) {
      ws.mixedArea[i0] += 0.5 * area;
      ws.mixedArea[i1] += 0.25 * area;
      ws.mixedArea[i2] += 0.25 * area;
    } else if (d1 < 0.0) {
      ws.mixedArea[i1] += 0.5 * area;
      ws.mixedArea[i0] += 0.25 * area;
      ws.mixedArea[i2] += 0.25 * area;
    } else {
      ws.mixedArea[i2] += 0.5 * area;
      ws.mixedArea[i0] += 0.25 * area;
      ws.mixedArea[i1] += 0.25 * area;
    }

    // Cotangent Laplace-Beltrami accumulation: sum_j cot(alpha_ij) * (p_i - p_j)
    ws.lapX[i0] += cot2 * (-e01x) + cot1 * e20x;
    ws.lapY[i0] += cot2 * (-e01y) + cot1 * e20y;
    ws.lapZ[i0] += cot2 * (-e01z) + cot1 * e20z;

    ws.lapX[i1] += cot2 * e01x + cot0 * (-e12x);
    ws.lapY[i1] += cot2 * e01y + cot0 * (-e12y);
    ws.lapZ[i1] += cot2 * e01z + cot0 * (-e12z);

    ws.lapX[i2] += cot1 * (-e20x) + cot0 * e12x;
    ws.lapY[i2] += cot1 * (-e20y) + cot0 * e12y;
    ws.lapZ[i2] += cot1 * (-e20z) + cot0 * e12z;
  }

  const twoPi: f64 = 6.2831853071795864769;
  let totalDeficit: f64 = 0.0;
  let sumKArea: f64 = 0.0;
  let sumAbsHArea: f64 = 0.0;
  let intArea: f64 = 0.0;

  for (let i: i32 = 0; i < nv; i++) {
    const area = unchecked(ws.mixedArea[i]);
    if (unchecked(m.isBnd[i]) != 0 || area <= 1e-14) {
      ws.gaussK[i] = 0.0;
      ws.meanH[i] = 0.0;
      continue;
    }
    const deficit = twoPi - unchecked(ws.angleSum[i]);
    totalDeficit += deficit;
    const K = deficit / area;

    const inv2A = 0.5 / area;
    const kx = unchecked(ws.lapX[i]) * inv2A;
    const ky = unchecked(ws.lapY[i]) * inv2A;
    const kz = unchecked(ws.lapZ[i]) * inv2A;
    const kMag = Math.sqrt(kx * kx + ky * ky + kz * kz);
    const dotN =
      kx * unchecked(ws.normX[i]) +
      ky * unchecked(ws.normY[i]) +
      kz * unchecked(ws.normZ[i]);
    const H = dotN >= 0.0 ? 0.5 * kMag : -0.5 * kMag;

    ws.gaussK[i] = K;
    ws.meanH[i] = H;
    sumKArea += K * area;
    sumAbsHArea += Math.abs(H) * area;
    intArea += area;
  }

  // Compute principal curvatures k1, k2 = H +/- sqrt(max(0, H^2 - K)) in pairs via f64x2 SIMD
  const zeroV = f64x2.splat(0.0);
  let maxK1: f64 = -1e30;
  let minK2: f64 = 1e30;

  let i: i32 = 0;
  for (; i + 2 <= nv; i += 2) {
    const vH = v128.load(ws.meanH.dataStart + ((i as usize) << 3));
    const vK = v128.load(ws.gaussK.dataStart + ((i as usize) << 3));
    const disc = f64x2.max(zeroV, f64x2.sub(f64x2.mul(vH, vH), vK));
    const root = f64x2.sqrt(disc);
    const vk1 = f64x2.add(vH, root);
    const vk2 = f64x2.sub(vH, root);
    v128.store(ws.k1.dataStart + ((i as usize) << 3), vk1);
    v128.store(ws.k2.dataStart + ((i as usize) << 3), vk2);

    const a1 = f64x2.extract_lane(vk1, 0);
    const b1 = f64x2.extract_lane(vk1, 1);
    const a2 = f64x2.extract_lane(vk2, 0);
    const b2 = f64x2.extract_lane(vk2, 1);
    if (a1 > maxK1) maxK1 = a1;
    if (b1 > maxK1) maxK1 = b1;
    if (a2 < minK2) minK2 = a2;
    if (b2 < minK2) minK2 = b2;
  }
  for (; i < nv; i++) {
    const H = unchecked(ws.meanH[i]);
    const K = unchecked(ws.gaussK[i]);
    const disc = H * H - K;
    const root = disc > 0.0 ? Math.sqrt(disc) : 0.0;
    const p1 = H + root;
    const p2 = H - root;
    ws.k1[i] = p1;
    ws.k2[i] = p2;
    if (p1 > maxK1) maxK1 = p1;
    if (p2 < minK2) minK2 = p2;
  }

  const out = new CurvatureSummary();
  out.totalDeficit = totalDeficit;
  out.totalArea = totalMeshArea;
  out.meanGaussK = intArea > 0.0 ? sumKArea / intArea : 0.0;
  out.meanAbsH = intArea > 0.0 ? sumAbsHArea / intArea : 0.0;
  out.maxK1 = maxK1;
  out.minK2 = minK2;
  return out;
}
