import "./abort";
import {
  analyzeMeshTopology,
  gMesh,
  normX,
  normY,
  normZ,
  polygonizeChunk,
  triIdx,
  vertX,
  vertY,
  vertZ,
} from "./marching_cubes";
import { sampleChunkSdf } from "./sdf";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function hashMesh(h: u64): u64 {
  h = mix64(h, <u64>gMesh.vertCount);
  h = mix64(h, <u64>gMesh.triCount);
  h = mix64(h, <u64>gMesh.weldedHits);
  h = mix64(h, <u64>gMesh.uniqueEdges);
  h = mix64(h, <u64>Math.round(gMesh.surfaceArea * 16.0));
  h = mix64(h, <u64>Math.round(Math.abs(gMesh.signedVolume) * 16.0));

  const vStep = gMesh.vertCount > 32 ? gMesh.vertCount / 32 : 1;
  for (let i: i32 = 0; i < gMesh.vertCount; i += vStep) {
    const qx = <i64>Mathf.round(unchecked(vertX[i]) * 256.0);
    const qy = <i64>Mathf.round(unchecked(vertY[i]) * 256.0);
    const qz = <i64>Mathf.round(unchecked(vertZ[i]) * 256.0);
    const nq = <i64>Mathf.round(
      (unchecked(normX[i]) + unchecked(normY[i]) + unchecked(normZ[i])) * 256.0
    );
    h = mix64(h, <u64>qx);
    h = mix64(h, <u64>qy);
    h = mix64(h, <u64>qz);
    h = mix64(h, <u64>nq);
  }
  if (gMesh.triCount > 0) {
    h = mix64(h, <u64>unchecked(triIdx[0]));
    h = mix64(h, <u64>unchecked(triIdx[gMesh.triCount * 3 - 1]));
  }
  return h;
}

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // 1. KAT: Sphere SDF (R = 8.35) -> must yield a closed watertight manifold with Euler V - E + F = 2
  sampleChunkSdf(0, 0);
  polygonizeChunk(0.0);
  analyzeMeshTopology();

  const euler = gMesh.vertCount - gMesh.uniqueEdges + gMesh.triCount;
  if (
    gMesh.vertCount < 500 ||
    gMesh.triCount < 1000 ||
    gMesh.boundaryEdges != 0 ||
    gMesh.nonManifoldEdges != 0 ||
    euler != 2 ||
    gMesh.weldedHits < gMesh.vertCount * 2
  ) {
    return 0xDEAD0001;
  }
  // Surface area of sphere R=8.35 is ~ 4*pi*8.35^2 ~= 876.16
  if (Math.abs(gMesh.surfaceArea - 876.16) > 25.0) {
    return 0xDEAD0002;
  }
  checksum = hashMesh(checksum);

  // 2. Procedural cave chunks: 4 Gyroid cavern chunks + 4 Karst cave chunks
  for (let i: i32 = 0; i < 4; i++) {
    sampleChunkSdf(1, <u32>(0x1234 + i * 7919));
    polygonizeChunk(0.0);
    analyzeMeshTopology();
    if (gMesh.triCount < 400 || gMesh.boundaryEdges != 0) {
      return 0xDEAD0003;
    }
    checksum = hashMesh(checksum);

    sampleChunkSdf(2, <u32>(0x9e37 + i * 6553));
    polygonizeChunk(0.0);
    analyzeMeshTopology();
    if (gMesh.triCount < 200 || gMesh.boundaryEdges != 0) {
      return 0xDEAD0004;
    }
    checksum = hashMesh(checksum);
  }

  return checksum;
}
