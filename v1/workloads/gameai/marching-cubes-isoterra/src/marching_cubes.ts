import { EDGE_TABLE, EDGE_V0, EDGE_V1, TRI_TABLE } from "./mc_tables";
import { CHUNK_N, SAMPLE_N, sampleAt } from "./sdf";

export const MAX_VERTS: i32 = 24576;
export const MAX_TRIS: i32 = 32768;
const HASH_CAP: i32 = 65536; // power of 2
const HASH_MASK: i32 = HASH_CAP - 1;

export const vertX = new StaticArray<f32>(MAX_VERTS);
export const vertY = new StaticArray<f32>(MAX_VERTS);
export const vertZ = new StaticArray<f32>(MAX_VERTS);
export const normX = new StaticArray<f32>(MAX_VERTS);
export const normY = new StaticArray<f32>(MAX_VERTS);
export const normZ = new StaticArray<f32>(MAX_VERTS);

export const triIdx = new StaticArray<i32>(MAX_TRIS * 3);

// Open-addressing hash map: canonical edge key -> welded vertex index
const edgeKeys = new StaticArray<u32>(HASH_CAP);
const edgeVals = new StaticArray<i32>(HASH_CAP);

// Topology verification open-addressing map for undirected mesh edges (Euler V - E + F)
const topoKeys = new StaticArray<u64>(HASH_CAP);
const topoCounts = new StaticArray<u8>(HASH_CAP);

export class MeshStats {
  vertCount: i32 = 0;
  triCount: i32 = 0;
  weldedHits: i32 = 0;
  surfaceArea: f64 = 0.0;
  signedVolume: f64 = 0.0;
  uniqueEdges: i32 = 0;
  boundaryEdges: i32 = 0;
  nonManifoldEdges: i32 = 0;
}

export const gMesh = new MeshStats();

// Corner offsets matching EDGE_TABLE / TRI_TABLE convention
const CX = StaticArray.fromArray<i32>([0, 1, 1, 0, 0, 1, 1, 0]);
const CY = StaticArray.fromArray<i32>([0, 0, 0, 0, 1, 1, 1, 1]);
const CZ = StaticArray.fromArray<i32>([0, 0, 1, 1, 0, 0, 1, 1]);

@inline
function hashU32(k: u32): i32 {
  let x = k ^ (k >> 16);
  x *= 0x7feb352d;
  x ^= x >> 15;
  x *= 0x846ca68b;
  x ^= x >> 16;
  return <i32>(x & <u32>HASH_MASK);
}

@inline
function canonicalEdgeKey(x: i32, y: i32, z: i32, edge: i32): u32 {
  let ex = x;
  let ey = y;
  let ez = z;
  let axis: i32 = 0;
  if (edge == 0) {
    axis = 0;
  } else if (edge == 1) {
    ex = x + 1;
    axis = 2;
  } else if (edge == 2) {
    ez = z + 1;
    axis = 0;
  } else if (edge == 3) {
    axis = 2;
  } else if (edge == 4) {
    ey = y + 1;
    axis = 0;
  } else if (edge == 5) {
    ex = x + 1;
    ey = y + 1;
    axis = 2;
  } else if (edge == 6) {
    ey = y + 1;
    ez = z + 1;
    axis = 0;
  } else if (edge == 7) {
    ey = y + 1;
    axis = 2;
  } else if (edge == 8) {
    axis = 1;
  } else if (edge == 9) {
    ex = x + 1;
    axis = 1;
  } else if (edge == 10) {
    ex = x + 1;
    ez = z + 1;
    axis = 1;
  } else {
    ez = z + 1;
    axis = 1;
  }
  // Pack +1 so key 0 is strictly reserved as empty sentinel
  return <u32>((((ez * 32 + ey) * 32 + ex) * 3 + axis) + 1);
}

@inline
function sdfGrad(gx: i32, gy: i32, gz: i32, outIdx: i32): void {
  const xm = gx > 0 ? gx - 1 : 0;
  const xp = gx < SAMPLE_N - 1 ? gx + 1 : SAMPLE_N - 1;
  const ym = gy > 0 ? gy - 1 : 0;
  const yp = gy < SAMPLE_N - 1 ? gy + 1 : SAMPLE_N - 1;
  const zm = gz > 0 ? gz - 1 : 0;
  const zp = gz < SAMPLE_N - 1 ? gz + 1 : SAMPLE_N - 1;
  const nx = sampleAt(xm, gy, gz) - sampleAt(xp, gy, gz);
  const ny = sampleAt(gx, ym, gz) - sampleAt(gx, yp, gz);
  const nz = sampleAt(gx, gy, zm) - sampleAt(gx, gy, zp);
  if (outIdx == 0) {
    tmpN0x = nx;
    tmpN0y = ny;
    tmpN0z = nz;
  } else {
    tmpN1x = nx;
    tmpN1y = ny;
    tmpN1z = nz;
  }
}

let tmpN0x: f32 = 0.0;
let tmpN0y: f32 = 0.0;
let tmpN0z: f32 = 0.0;
let tmpN1x: f32 = 0.0;
let tmpN1y: f32 = 0.0;
let tmpN1z: f32 = 0.0;

function getOrInsertVertex(
  x: i32,
  y: i32,
  z: i32,
  edge: i32,
  cVal: StaticArray<f32>,
  iso: f32
): i32 {
  const key = canonicalEdgeKey(x, y, z, edge);
  let slot = hashU32(key);
  while (true) {
    const k = unchecked(edgeKeys[slot]);
    if (k == key) {
      gMesh.weldedHits += 1;
      return unchecked(edgeVals[slot]);
    }
    if (k == 0) break;
    slot = (slot + 1) & HASH_MASK;
  }

  const vid = gMesh.vertCount;
  if (vid >= MAX_VERTS) return 0;

  const v0 = unchecked(EDGE_V0[edge]);
  const v1 = unchecked(EDGE_V1[edge]);
  const val0 = unchecked(cVal[v0]);
  const val1 = unchecked(cVal[v1]);
  const denom = val1 - val0;
  let t: f32 = 0.5;
  if (Mathf.abs(denom) > 1e-6) {
    t = (iso - val0) / denom;
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
  }

  const x0 = x + unchecked(CX[v0]);
  const y0 = y + unchecked(CY[v0]);
  const z0 = z + unchecked(CZ[v0]);
  const x1 = x + unchecked(CX[v1]);
  const y1 = y + unchecked(CY[v1]);
  const z1 = z + unchecked(CZ[v1]);

  const px = <f32>x0 + t * <f32>(x1 - x0);
  const py = <f32>y0 + t * <f32>(y1 - y0);
  const pz = <f32>z0 + t * <f32>(z1 - z0);

  sdfGrad(x0, y0, z0, 0);
  sdfGrad(x1, y1, z1, 1);
  let nx = tmpN0x + t * (tmpN1x - tmpN0x);
  let ny = tmpN0y + t * (tmpN1y - tmpN0y);
  let nz = tmpN0z + t * (tmpN1z - tmpN0z);
  const nlen = Mathf.sqrt(nx * nx + ny * ny + nz * nz);
  if (nlen > <f32>1e-6) {
    const inv: f32 = <f32>1.0 / nlen;
    nx *= inv;
    ny *= inv;
    nz *= inv;
  }

  unchecked((vertX[vid] = px));
  unchecked((vertY[vid] = py));
  unchecked((vertZ[vid] = pz));
  unchecked((normX[vid] = nx));
  unchecked((normY[vid] = ny));
  unchecked((normZ[vid] = nz));

  unchecked((edgeKeys[slot] = key));
  unchecked((edgeVals[slot] = vid));
  gMesh.vertCount = vid + 1;
  return vid;
}

const cornerVal = new StaticArray<f32>(8);
const edgeVerts = new StaticArray<i32>(12);

export function polygonizeChunk(iso: f32): void {
  gMesh.vertCount = 0;
  gMesh.triCount = 0;
  gMesh.weldedHits = 0;
  gMesh.surfaceArea = 0.0;
  gMesh.signedVolume = 0.0;
  gMesh.uniqueEdges = 0;
  gMesh.boundaryEdges = 0;
  gMesh.nonManifoldEdges = 0;

  for (let i: i32 = 0; i < HASH_CAP; i++) {
    unchecked((edgeKeys[i] = 0));
  }

  for (let z: i32 = 0; z < CHUNK_N; z++) {
    for (let y: i32 = 0; y < CHUNK_N; y++) {
      for (let x: i32 = 0; x < CHUNK_N; x++) {
        let cubeIndex: i32 = 0;
        for (let c: i32 = 0; c < 8; c++) {
          const v = sampleAt(x + unchecked(CX[c]), y + unchecked(CY[c]), z + unchecked(CZ[c]));
          unchecked((cornerVal[c] = v));
          if (v < iso) cubeIndex |= 1 << c;
        }

        const edgeMask = unchecked(EDGE_TABLE[cubeIndex]);
        if (edgeMask == 0) continue;

        for (let e: i32 = 0; e < 12; e++) {
          if ((<i32>edgeMask & (1 << e)) != 0) {
            unchecked((edgeVerts[e] = getOrInsertVertex(x, y, z, e, cornerVal, iso)));
          }
        }

        const rowOff = cubeIndex * 16;
        for (let t: i32 = 0; t < 16; t += 3) {
          const e0 = unchecked(TRI_TABLE[rowOff + t]);
          if (e0 < 0) break;
          const e1 = unchecked(TRI_TABLE[rowOff + t + 1]);
          const e2 = unchecked(TRI_TABLE[rowOff + t + 2]);

          const i0 = unchecked(edgeVerts[e0]);
          const i1 = unchecked(edgeVerts[e1]);
          const i2 = unchecked(edgeVerts[e2]);
          if (i0 == i1 || i1 == i2 || i2 == i0) continue;

          const tc = gMesh.triCount;
          if (tc >= MAX_TRIS) break;
          const base = tc * 3;
          unchecked((triIdx[base] = i0));
          unchecked((triIdx[base + 1] = i1));
          unchecked((triIdx[base + 2] = i2));
          gMesh.triCount = tc + 1;

          // Accumulate triangle area and signed volume
          const ax = <f64>unchecked(vertX[i0]);
          const ay = <f64>unchecked(vertY[i0]);
          const az = <f64>unchecked(vertZ[i0]);
          const bx = <f64>unchecked(vertX[i1]);
          const by = <f64>unchecked(vertY[i1]);
          const bz = <f64>unchecked(vertZ[i1]);
          const cx = <f64>unchecked(vertX[i2]);
          const cy = <f64>unchecked(vertY[i2]);
          const cz = <f64>unchecked(vertZ[i2]);

          const abx = bx - ax;
          const aby = by - ay;
          const abz = bz - az;
          const acx = cx - ax;
          const acy = cy - ay;
          const acz = cz - az;
          const crx = aby * acz - abz * acy;
          const cry = abz * acx - abx * acz;
          const crz = abx * acy - aby * acx;

          gMesh.surfaceArea += 0.5 * Math.sqrt(crx * crx + cry * cry + crz * crz);
          gMesh.signedVolume +=
            (ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx)) /
            6.0;
        }
      }
    }
  }
}

@inline
function insertTopoEdge(a: i32, b: i32): void {
  const lo: u64 = <u64>(a < b ? a : b);
  const hi: u64 = <u64>(a < b ? b : a);
  const key: u64 = (lo << 20) | hi | (<u64>1 << 40);
  let h: u64 = key * 0x9e3779b97f4a7c15;
  let slot = <i32>((h ^ (h >> 32)) & <u64>HASH_MASK);
  while (true) {
    const k = unchecked(topoKeys[slot]);
    if (k == key) {
      unchecked((topoCounts[slot] = topoCounts[slot] + 1));
      return;
    }
    if (k == 0) {
      unchecked((topoKeys[slot] = key));
      unchecked((topoCounts[slot] = 1));
      gMesh.uniqueEdges += 1;
      return;
    }
    slot = (slot + 1) & HASH_MASK;
  }
}

export function analyzeMeshTopology(): void {
  for (let i: i32 = 0; i < HASH_CAP; i++) {
    unchecked((topoKeys[i] = 0));
    unchecked((topoCounts[i] = 0));
  }
  gMesh.uniqueEdges = 0;
  gMesh.boundaryEdges = 0;
  gMesh.nonManifoldEdges = 0;

  const tc = gMesh.triCount;
  for (let t: i32 = 0; t < tc; t++) {
    const b = t * 3;
    const i0 = unchecked(triIdx[b]);
    const i1 = unchecked(triIdx[b + 1]);
    const i2 = unchecked(triIdx[b + 2]);
    insertTopoEdge(i0, i1);
    insertTopoEdge(i1, i2);
    insertTopoEdge(i2, i0);
  }

  for (let i: i32 = 0; i < HASH_CAP; i++) {
    if (unchecked(topoKeys[i]) != 0) {
      const cnt = unchecked(topoCounts[i]);
      if (cnt == 1) gMesh.boundaryEdges += 1;
      else if (cnt > 2) gMesh.nonManifoldEdges += 1;
    }
  }
}
