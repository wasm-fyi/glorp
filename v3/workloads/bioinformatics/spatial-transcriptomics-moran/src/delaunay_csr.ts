import { N_SPOTS, spotX, spotY } from "./tissue";

const MAX_TRIS: i32 = 1024;
const MAX_BAD: i32 = 128;
const MAX_POLY_EDGES: i32 = 256;
const MAX_CSR_EDGES: i32 = 4096;

// Triangulation workspace (total vertices = N_SPOTS + 3 super-triangle vertices)
const vx = new StaticArray<f64>(N_SPOTS + 3);
const vy = new StaticArray<f64>(N_SPOTS + 3);

const triA = new StaticArray<i32>(MAX_TRIS);
const triB = new StaticArray<i32>(MAX_TRIS);
const triC = new StaticArray<i32>(MAX_TRIS);
const triAlive = new StaticArray<u8>(MAX_TRIS);

const badTris = new StaticArray<i32>(MAX_BAD);
const edgeU = new StaticArray<i32>(MAX_POLY_EDGES);
const edgeV = new StaticArray<i32>(MAX_POLY_EDGES);
const edgeDup = new StaticArray<u8>(MAX_POLY_EDGES);

// Raw edge list before CSR deduplication
const rawU = new StaticArray<i32>(MAX_TRIS * 6);
const rawV = new StaticArray<i32>(MAX_TRIS * 6);

// Exported CSR spatial weights matrix
export const csrRowPtr = new StaticArray<i32>(N_SPOTS + 1);
export const csrColIdx = new StaticArray<i32>(MAX_CSR_EDGES);
export const csrWeights = new StaticArray<f32>(MAX_CSR_EDGES);
export const csrRowSum = new StaticArray<f64>(N_SPOTS);

export let numDelaunayTris: i32 = 0;
export let numCsrEdges: i32 = 0;
export let s0Total: f64 = 0.0;
export let s1Total: f64 = 0.0;
export let s2Total: f64 = 0.0;

@inline
function orient2d(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64): f64 {
  return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

function inCircumcircle(p: i32, a: i32, b: i32, c: i32): bool {
  // Ensure CCW orientation of (a, b, c)
  let ia = a;
  let ib = b;
  let ic = c;
  if (orient2d(vx[ia], vy[ia], vx[ib], vy[ib], vx[ic], vy[ic]) < 0.0) {
    const tmp = ib;
    ib = ic;
    ic = tmp;
  }

  const ax = vx[ia] - vx[p];
  const ay = vy[ia] - vy[p];
  const bx = vx[ib] - vx[p];
  const by = vy[ib] - vy[p];
  const cx = vx[ic] - vx[p];
  const cy = vy[ic] - vy[p];

  const det =
    (ax * ax + ay * ay) * (bx * cy - cx * by) -
    (bx * bx + by * by) * (ax * cy - cx * ay) +
    (cx * cx + cy * cy) * (ax * by - bx * ay);
  return det > 1e-12;
}

export function buildDelaunaySpatialCsr(maxEdgeLen: f64, kernelScale: f64): void {
  // Copy points and append bounding super-triangle
  let minX = 1e9;
  let minY = 1e9;
  let maxX = -1e9;
  let maxY = -1e9;
  for (let i = 0; i < N_SPOTS; i++) {
    const x = spotX[i];
    const y = spotY[i];
    vx[i] = x;
    vy[i] = y;
    if (x < minX) minX = x;
    if (y < minY) minY = y;
    if (x > maxX) maxX = x;
    if (y > maxY) maxY = y;
  }

  const dx = maxX - minX;
  const dy = maxY - minY;
  const dMax = dx > dy ? dx : dy;
  const midX = 0.5 * (minX + maxX);
  const midY = 0.5 * (minY + maxY);

  const s0 = N_SPOTS;
  const s1 = N_SPOTS + 1;
  const s2 = N_SPOTS + 2;
  vx[s0] = midX - 20.0 * dMax;
  vy[s0] = midY - dMax;
  vx[s1] = midX;
  vy[s1] = midY + 20.0 * dMax;
  vx[s2] = midX + 20.0 * dMax;
  vy[s2] = midY - dMax;

  for (let t = 0; t < MAX_TRIS; t++) triAlive[t] = 0;
  triA[0] = s0;
  triB[0] = s1;
  triC[0] = s2;
  triAlive[0] = 1;
  let triCap = 1;

  // Bowyer-Watson incremental Delaunay insertion
  for (let p = 0; p < N_SPOTS; p++) {
    let badCnt = 0;
    for (let t = 0; t < triCap; t++) {
      if (triAlive[t] == 0) continue;
      if (inCircumcircle(p, triA[t], triB[t], triC[t])) {
        if (badCnt < MAX_BAD) badTris[badCnt++] = t;
      }
    }

    let polyCnt = 0;
    for (let bi = 0; bi < badCnt; bi++) {
      const t = badTris[bi];
      const a = triA[t];
      const b = triB[t];
      const c = triC[t];
      const ePairs = [a, b, b, c, c, a];
      for (let e = 0; e < 3; e++) {
        if (polyCnt < MAX_POLY_EDGES) {
          edgeU[polyCnt] = ePairs[e * 2];
          edgeV[polyCnt] = ePairs[e * 2 + 1];
          edgeDup[polyCnt] = 0;
          polyCnt++;
        }
      }
      triAlive[t] = 0;
    }

    // Mark shared internal cavity edges as duplicates
    for (let i = 0; i < polyCnt; i++) {
      if (edgeDup[i] != 0) continue;
      for (let j = i + 1; j < polyCnt; j++) {
        if (
          (edgeU[i] == edgeU[j] && edgeV[i] == edgeV[j]) ||
          (edgeU[i] == edgeV[j] && edgeV[i] == edgeU[j])
        ) {
          edgeDup[i] = 1;
          edgeDup[j] = 1;
        }
      }
    }

    // Re-triangulate cavity boundary edges with point p
    let freeHint = 0;
    for (let i = 0; i < polyCnt; i++) {
      if (edgeDup[i] != 0) continue;
      while (freeHint < triCap && triAlive[freeHint] != 0) freeHint++;
      const slot = freeHint < triCap ? freeHint : triCap++;
      if (slot < MAX_TRIS) {
        triA[slot] = edgeU[i];
        triB[slot] = edgeV[i];
        triC[slot] = p;
        triAlive[slot] = 1;
      }
    }
  }

  // Extract undirected edges from triangles not touching super-triangle vertices
  numDelaunayTris = 0;
  let rawCnt = 0;
  for (let t = 0; t < triCap; t++) {
    if (triAlive[t] == 0) continue;
    const a = triA[t];
    const b = triB[t];
    const c = triC[t];
    if (a >= N_SPOTS || b >= N_SPOTS || c >= N_SPOTS) continue;
    numDelaunayTris++;
    const pairs = [a, b, b, a, b, c, c, b, c, a, a, c];
    for (let k = 0; k < 6; k++) {
      if (rawCnt < MAX_TRIS * 6) {
        rawU[rawCnt] = pairs[k * 2];
        rawV[rawCnt] = pairs[k * 2 + 1];
        rawCnt++;
      }
    }
  }

  // Bucket directed edges by u, deduplicate, filter by maxEdgeLen, and build CSR
  for (let i = 0; i <= N_SPOTS; i++) csrRowPtr[i] = 0;
  numCsrEdges = 0;
  s0Total = 0.0;
  s1Total = 0.0;
  s2Total = 0.0;

  const maxLen2 = maxEdgeLen * maxEdgeLen;
  const inv2L2 = 1.0 / (2.0 * kernelScale * kernelScale);

  for (let u = 0; u < N_SPOTS; u++) {
    csrRowPtr[u] = numCsrEdges;
    let rSum = 0.0;

    for (let e = 0; e < rawCnt; e++) {
      if (rawU[e] != u) continue;
      const v = rawV[e];

      // Deduplicate neighbor v in u's row
      let seen = false;
      for (let k = csrRowPtr[u]; k < numCsrEdges; k++) {
        if (csrColIdx[k] == v) {
          seen = true;
          break;
        }
      }
      if (seen) continue;

      const dxu = spotX[u] - spotX[v];
      const dyu = spotY[u] - spotY[v];
      const d2 = dxu * dxu + dyu * dyu;
      if (d2 > maxLen2) continue;

      const w = Math.exp(-d2 * inv2L2);
      if (numCsrEdges < MAX_CSR_EDGES) {
        csrColIdx[numCsrEdges] = v;
        csrWeights[numCsrEdges] = f32(w);
        numCsrEdges++;
        rSum += w;
        s0Total += w;
        // Since spatial kernel is symmetric (w_uv == w_vu), (w_uv + w_vu)^2 = 4 * w^2
        s1Total += 2.0 * w * w;
      }
    }

    csrRowSum[u] = rSum;
    // Symmetric row & col sums => (w_{i.} + w_{.i})^2 = 4 * rSum^2
    s2Total += 4.0 * rSum * rSum;
  }
  csrRowPtr[N_SPOTS] = numCsrEdges;
}
