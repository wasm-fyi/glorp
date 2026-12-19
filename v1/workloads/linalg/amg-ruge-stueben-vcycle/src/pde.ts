// Unstructured & Heterogeneous Elliptic PDE Sparse Matrix Assemblers
// Builds three real SPD elliptic PDE systems with exact manufactured solutions:
//   1. 2D Anisotropic Heterogeneous Diffusion-Reaction with 50x Material Jumps & Cutout
//   2. 2D Unstructured Irregular-Degree Planar Stiffness Graph (Delaunay-like FEM)
//   3. 3D Variable-Coefficient Anisotropic Elliptic PDE on 10x10x10 Mesh

import { arenaAllocF64, arenaAllocI32, arenaMark, arenaRewind, zeroI32 } from "./arena";
import { csrAlloc, csrColIdx, csrExtractDiag, csrRowPtr, csrSetNnz, csrSpMV, csrVal } from "./csr";

@inline
function xorshift32(s: u32): u32 {
  s ^= s << 13;
  s ^= s >> 17;
  s ^= s << 5;
  return s;
}

// Helper: insert sorted (col, val) into a single CSR row (accumulates duplicate columns)
function insertRowEntry(
  colsBuf: usize,
  valsBuf: usize,
  len: i32,
  col: i32,
  val: f64
): i32 {
  for (let i: i32 = 0; i < len; i++) {
    const c = load<i32>(colsBuf + ((<usize>i) << 2));
    if (c == col) {
      const vSlot = valsBuf + ((<usize>i) << 3);
      store<f64>(vSlot, load<f64>(vSlot) + val);
      return len;
    }
    if (c > col) {
      for (let j: i32 = len; j > i; j--) {
        store<i32>(colsBuf + ((<usize>j) << 2), load<i32>(colsBuf + ((<usize>(j - 1)) << 2)));
        store<f64>(valsBuf + ((<usize>j) << 3), load<f64>(valsBuf + ((<usize>(j - 1)) << 3)));
      }
      store<i32>(colsBuf + ((<usize>i) << 2), col);
      store<f64>(valsBuf + ((<usize>i) << 3), val);
      return len + 1;
    }
  }
  store<i32>(colsBuf + ((<usize>len) << 2), col);
  store<f64>(valsBuf + ((<usize>len) << 3), val);
  return len + 1;
}

// Spatially varying conductivity K(x, y) with 50x jump across interface
@inline
function conductivity2D(x: f64, y: f64): f64 {
  const inBlockA = x > 0.25 && x < 0.72 && y > 0.20 && y < 0.55;
  const inBlockB = x > 0.55 && y > 0.62;
  if (inBlockA) return 50.0;
  if (inBlockB) return 0.1;
  return 1.0 + 0.5 * x * y;
}

// ----------------------------------------------------------------------------
// Problem 1: 2D Anisotropic Heterogeneous Diffusion-Reaction PDE (9-pt stencil)
//   -div(K(x,y) * diag(eps_x, eps_y) * grad u) + sigma * u = f
//   Includes heterogeneous 50x jumps, strong anisotropy (25:1), diagonal
//   9-point FEM couplings, and an interior Dirichlet cutout hole.
// ----------------------------------------------------------------------------
export function assemble2DAnisotropicHeteroPDE(
  nx: i32,
  ny: i32,
  uExactPtr: usize,
  bOutPtr: usize
): i32 {
  const n = nx * ny;
  const maxNnz = n * 9;
  const aId = csrAlloc(n, n, maxNnz);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);

  const mark = arenaMark();
  const rowCols = arenaAllocI32(16);
  const rowVals = arenaAllocF64(16);

  const invNx = 1.0 / <f64>(nx + 1);
  const invNy = 1.0 / <f64>(ny + 1);
  const epsX: f64 = 25.0; // Strong x-anisotropy (25:1)
  const epsY: f64 = 1.0;
  const diagCross: f64 = 0.35; // 9-point cross-diffusion coupling
  const sigma: f64 = 0.08;

  let writePos: i32 = 0;
  store<i32>(rp, 0);

  for (let iy: i32 = 0; iy < ny; iy++) {
    const y = <f64>(iy + 1) * invNy;
    for (let ix: i32 = 0; ix < nx; ix++) {
      const x = <f64>(ix + 1) * invNx;
      const idx = iy * nx + ix;

      // Smooth manufactured solution u_exact(x, y)
      const uEx = x * (1.0 - x) * y * (1.0 - y) * (1.0 + 3.0 * x - 2.0 * y + 4.0 * x * y);
      store<f64>(uExactPtr + ((<usize>idx) << 3), uEx);

      // Perforated interior Dirichlet hole
      const isHole = ix >= nx / 3 && ix <= nx / 2 && iy >= ny / 2 && iy <= (2 * ny) / 3;
      if (isHole) {
        store<i32>(ci + ((<usize>writePos) << 2), idx);
        store<f64>(vl + ((<usize>writePos) << 3), 100.0);
        writePos++;
        store<i32>(rp + ((<usize>(idx + 1)) << 2), writePos);
        continue;
      }

      const kCenter = conductivity2D(x, y);
      let diagSum: f64 = sigma;
      let rLen: i32 = 0;

      // 8 neighbors (cardinal + diagonal) with harmonic-averaged interface conductivity
      for (let dy: i32 = -1; dy <= 1; dy++) {
        for (let dx: i32 = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          const jx = ix + dx;
          const jy = iy + dy;
          const baseW: f64 =
            dx != 0 && dy != 0
              ? diagCross
              : dx != 0
              ? epsX
              : epsY;

          if (jx < 0 || jx >= nx || jy < 0 || jy >= ny) {
            // Outer Dirichlet boundary contributes strictly to diagonal
            diagSum += baseW * kCenter;
            continue;
          }

          const jIsHole = jx >= nx / 3 && jx <= nx / 2 && jy >= ny / 2 && jy <= (2 * ny) / 3;
          const kx = <f64>(jx + 1) * invNx;
          const ky = <f64>(jy + 1) * invNy;
          const kNb = conductivity2D(kx, ky);
          // Symmetric harmonic mean guarantees exact A = A^T (SPD!)
          const kHarm = (2.0 * kCenter * kNb) / (kCenter + kNb);
          const w = baseW * kHarm;
          diagSum += w;
          if (!jIsHole) {
            const jIdx = jy * nx + jx;
            rLen = insertRowEntry(rowCols, rowVals, rLen, jIdx, -w);
          }
        }
      }

      rLen = insertRowEntry(rowCols, rowVals, rLen, idx, diagSum);
      for (let t: i32 = 0; t < rLen; t++) {
        store<i32>(ci + ((<usize>writePos) << 2), load<i32>(rowCols + ((<usize>t) << 2)));
        store<f64>(vl + ((<usize>writePos) << 3), load<f64>(rowVals + ((<usize>t) << 3)));
        writePos++;
      }
      store<i32>(rp + ((<usize>(idx + 1)) << 2), writePos);
    }
  }

  csrSetNnz(aId, writePos);
  csrExtractDiag(aId);
  arenaRewind(mark);

  // Exact RHS b = A * u_exact
  csrSpMV(aId, uExactPtr, bOutPtr);
  return aId;
}

// ----------------------------------------------------------------------------
// Problem 2: Unstructured Irregular-Degree Planar FEM Graph Stiffness Matrix
//   Generates N vertices on a jittered planar mesh with irregular connectivity
//   (4 to 11 neighbors per vertex, long-range cross-links, variable stiffness),
//   strictly symmetric positive definite with Dirichlet boundary anchoring.
// ----------------------------------------------------------------------------
export function assembleUnstructuredGraphStiffness(
  nx: i32,
  ny: i32,
  uExactPtr: usize,
  bOutPtr: usize
): i32 {
  const n = nx * ny;
  const mark = arenaMark();
  const px = arenaAllocF64(n);
  const py = arenaAllocF64(n);

  // Generate jittered planar coordinates
  let rng: u32 = 0x51a7c3d9;
  for (let iy: i32 = 0; iy < ny; iy++) {
    for (let ix: i32 = 0; ix < nx; ix++) {
      const idx = iy * nx + ix;
      rng = xorshift32(rng);
      const jx = (<f64>(rng & 0xffff) / 65535.0 - 0.5) * 0.42;
      rng = xorshift32(rng);
      const jy = (<f64>(rng & 0xffff) / 65535.0 - 0.5) * 0.42;
      const x = (<f64>ix + 0.5 + jx) / <f64>nx;
      const y = (<f64>iy + 0.5 + jy) / <f64>ny;
      store<f64>(px + ((<usize>idx) << 3), x);
      store<f64>(py + ((<usize>idx) << 3), y);
      const uEx = (x - 0.5) * (x - 0.5) + 0.7 * (y - 0.3) * (y - 0.3) + 0.4 * x * y;
      store<f64>(uExactPtr + ((<usize>idx) << 3), uEx);
    }
  }

  // Build undirected edge list (u < v) from 5x5 local neighborhood within radius r_cut
  const maxEdges = n * 8;
  const edgeU = arenaAllocI32(maxEdges);
  const edgeV = arenaAllocI32(maxEdges);
  const edgeW = arenaAllocF64(maxEdges);
  const deg = arenaAllocI32(n);
  zeroI32(deg, n);

  const hx = 1.0 / <f64>nx;
  const hy = 1.0 / <f64>ny;
  const rCut2 = 2.35 * (hx * hx + hy * hy);
  let numEdges: i32 = 0;

  for (let iy: i32 = 0; iy < ny; iy++) {
    for (let ix: i32 = 0; ix < nx; ix++) {
      const u = iy * nx + ix;
      const ux = load<f64>(px + ((<usize>u) << 3));
      const uy = load<f64>(py + ((<usize>u) << 3));

      for (let dy: i32 = -2; dy <= 2; dy++) {
        for (let dx: i32 = -2; dx <= 2; dx++) {
          const jx = ix + dx;
          const jy = iy + dy;
          if (jx < 0 || jx >= nx || jy < 0 || jy >= ny) continue;
          const v = jy * nx + jx;
          if (v <= u) continue;

          const vx = load<f64>(px + ((<usize>v) << 3));
          const vy = load<f64>(py + ((<usize>v) << 3));
          const ddx = vx - ux;
          const ddy = vy - uy;
          const dist2 = ddx * ddx + ddy * ddy;
          if (dist2 <= rCut2 && numEdges < maxEdges) {
            // Distance-weighted anisotropic FEM stiffness weight
            const midX = 0.5 * (ux + vx);
            const midY = 0.5 * (uy + vy);
            const matK = midX + midY > 1.05 ? 12.0 : 1.0;
            const w = matK / (dist2 + 0.15 * hx * hy);
            store<i32>(edgeU + ((<usize>numEdges) << 2), u);
            store<i32>(edgeV + ((<usize>numEdges) << 2), v);
            store<f64>(edgeW + ((<usize>numEdges) << 3), w);
            store<i32>(deg + ((<usize>u) << 2), load<i32>(deg + ((<usize>u) << 2)) + 1);
            store<i32>(deg + ((<usize>v) << 2), load<i32>(deg + ((<usize>v) << 2)) + 1);
            numEdges++;
          }
        }
      }
    }
  }

  // Assemble symmetric CSR stiffness matrix from undirected edge list
  const nnz = n + 2 * numEdges;
  const aId = csrAlloc(n, n, nnz);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);

  const diagBuf = arenaAllocF64(n);
  const writeCursor = arenaAllocI32(n);

  let pos: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(rp + ((<usize>i) << 2), pos);
    store<i32>(writeCursor + ((<usize>i) << 2), pos);
    // Boundary anchoring penalty for outer ring vertices (guarantees SPD!)
    const ix = i % nx;
    const iy = i / nx;
    const isBnd = ix == 0 || ix == nx - 1 || iy == 0 || iy == ny - 1;
    store<f64>(diagBuf + ((<usize>i) << 3), isBnd ? 500.0 : 0.25);
    pos += load<i32>(deg + ((<usize>i) << 2)) + 1;
  }
  store<i32>(rp + ((<usize>n) << 2), pos);

  // Scatter off-diagonal entries symmetrically
  for (let e: i32 = 0; e < numEdges; e++) {
    const u = load<i32>(edgeU + ((<usize>e) << 2));
    const v = load<i32>(edgeV + ((<usize>e) << 2));
    const w = load<f64>(edgeW + ((<usize>e) << 3));

    const cuSlot = writeCursor + ((<usize>u) << 2);
    const pu = load<i32>(cuSlot);
    store<i32>(cuSlot, pu + 1);
    store<i32>(ci + ((<usize>pu) << 2), v);
    store<f64>(vl + ((<usize>pu) << 3), -w);
    store<f64>(diagBuf + ((<usize>u) << 3), load<f64>(diagBuf + ((<usize>u) << 3)) + w);

    const cvSlot = writeCursor + ((<usize>v) << 2);
    const pv = load<i32>(cvSlot);
    store<i32>(cvSlot, pv + 1);
    store<i32>(ci + ((<usize>pv) << 2), u);
    store<f64>(vl + ((<usize>pv) << 3), -w);
    store<f64>(diagBuf + ((<usize>v) << 3), load<f64>(diagBuf + ((<usize>v) << 3)) + w);
  }

  // Append diagonal entry to each row and sort columns within each row
  for (let i: i32 = 0; i < n; i++) {
    const pDiag = load<i32>(writeCursor + ((<usize>i) << 2));
    store<i32>(ci + ((<usize>pDiag) << 2), i);
    store<f64>(vl + ((<usize>pDiag) << 3), load<f64>(diagBuf + ((<usize>i) << 3)));

    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    for (let a: i32 = start + 1; a < end; a++) {
      const cKey = load<i32>(ci + ((<usize>a) << 2));
      const vKey = load<f64>(vl + ((<usize>a) << 3));
      let b = a - 1;
      while (b >= start && load<i32>(ci + ((<usize>b) << 2)) > cKey) {
        store<i32>(ci + ((<usize>(b + 1)) << 2), load<i32>(ci + ((<usize>b) << 2)));
        store<f64>(vl + ((<usize>(b + 1)) << 3), load<f64>(vl + ((<usize>b) << 3)));
        b--;
      }
      store<i32>(ci + ((<usize>(b + 1)) << 2), cKey);
      store<f64>(vl + ((<usize>(b + 1)) << 3), vKey);
    }
  }

  csrExtractDiag(aId);
  // Note: csrAlloc happened after mark, so do not rewind past aId!
  // Compute exact RHS b = A * u_exact
  csrSpMV(aId, uExactPtr, bOutPtr);
  return aId;
}

// ----------------------------------------------------------------------------
// Problem 3: 3D Variable-Coefficient Anisotropic Elliptic PDE (10x10x10)
//   7-point + xy cross-diagonal couplings, 10:4:1 anisotropy, heterogeneous core
// ----------------------------------------------------------------------------
export function assemble3DAnisotropicPDE(
  nx: i32,
  ny: i32,
  nz: i32,
  uExactPtr: usize,
  bOutPtr: usize
): i32 {
  const n = nx * ny * nz;
  const maxNnz = n * 11;
  const aId = csrAlloc(n, n, maxNnz);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);

  const mark = arenaMark();
  const rowCols = arenaAllocI32(16);
  const rowVals = arenaAllocF64(16);

  let writePos: i32 = 0;
  store<i32>(rp, 0);

  for (let iz: i32 = 0; iz < nz; iz++) {
    const z = <f64>(iz + 1) / <f64>(nz + 1);
    for (let iy: i32 = 0; iy < ny; iy++) {
      const y = <f64>(iy + 1) / <f64>(ny + 1);
      for (let ix: i32 = 0; ix < nx; ix++) {
        const x = <f64>(ix + 1) / <f64>(nx + 1);
        const idx = (iz * ny + iy) * nx + ix;

        const uEx = x * (1.0 - x) * y * (1.0 - y) * z * (1.0 - z) * (2.0 + x - 0.5 * y + 1.5 * z);
        store<f64>(uExactPtr + ((<usize>idx) << 3), uEx);

        const kC = x > 0.3 && x < 0.7 && y > 0.3 && y < 0.7 && z > 0.3 && z < 0.7 ? 15.0 : 1.0;
        let diagSum: f64 = 0.05;
        let rLen: i32 = 0;

        // 6 cardinal 3D neighbors with 10:4:1 anisotropy
        const dirs = 6;
        for (let d: i32 = 0; d < dirs; d++) {
          let jx = ix;
          let jy = iy;
          let jz = iz;
          let wBase: f64 = 1.0;
          if (d == 0) { jx--; wBase = 10.0; }
          else if (d == 1) { jx++; wBase = 10.0; }
          else if (d == 2) { jy--; wBase = 4.0; }
          else if (d == 3) { jy++; wBase = 4.0; }
          else if (d == 4) { jz--; wBase = 1.0; }
          else { jz++; wBase = 1.0; }

          if (jx < 0 || jx >= nx || jy < 0 || jy >= ny || jz < 0 || jz >= nz) {
            diagSum += wBase * kC;
          } else {
            const nxC = <f64>(jx + 1) / <f64>(nx + 1);
            const nyC = <f64>(jy + 1) / <f64>(ny + 1);
            const nzC = <f64>(jz + 1) / <f64>(nz + 1);
            const kNb = nxC > 0.3 && nxC < 0.7 && nyC > 0.3 && nyC < 0.7 && nzC > 0.3 && nzC < 0.7 ? 15.0 : 1.0;
            const w = wBase * (2.0 * kC * kNb) / (kC + kNb);
            diagSum += w;
            const jIdx = (jz * ny + jy) * nx + jx;
            rLen = insertRowEntry(rowCols, rowVals, rLen, jIdx, -w);
          }
        }

        // 4 xy-plane diagonal couplings
        for (let dy: i32 = -1; dy <= 1; dy += 2) {
          for (let dx: i32 = -1; dx <= 1; dx += 2) {
            const jx = ix + dx;
            const jy = iy + dy;
            if (jx < 0 || jx >= nx || jy < 0 || jy >= ny) {
              diagSum += 0.3 * kC;
            } else {
              const nxC = <f64>(jx + 1) / <f64>(nx + 1);
              const nyC = <f64>(jy + 1) / <f64>(ny + 1);
              const kNb = nxC > 0.3 && nxC < 0.7 && nyC > 0.3 && nyC < 0.7 && z > 0.3 && z < 0.7 ? 15.0 : 1.0;
              const w = 0.3 * (2.0 * kC * kNb) / (kC + kNb);
              diagSum += w;
              const jIdx = (iz * ny + jy) * nx + jx;
              rLen = insertRowEntry(rowCols, rowVals, rLen, jIdx, -w);
            }
          }
        }

        rLen = insertRowEntry(rowCols, rowVals, rLen, idx, diagSum);
        for (let t: i32 = 0; t < rLen; t++) {
          store<i32>(ci + ((<usize>writePos) << 2), load<i32>(rowCols + ((<usize>t) << 2)));
          store<f64>(vl + ((<usize>writePos) << 3), load<f64>(rowVals + ((<usize>t) << 3)));
          writePos++;
        }
        store<i32>(rp + ((<usize>(idx + 1)) << 2), writePos);
      }
    }
  }

  csrSetNnz(aId, writePos);
  csrExtractDiag(aId);
  arenaRewind(mark);

  csrSpMV(aId, uExactPtr, bOutPtr);
  return aId;
}
