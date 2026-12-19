import "./abort";
import { mat3NormalFromMat4, mat4FromTRS } from "./math3d";
import { evalSkeletonPose, initSkeleton, NUM_JOINTS, skinMat } from "./skeleton";
import {
  boneWeight,
  buildArticulatedMesh,
  colorBuf,
  defNorm,
  defPos,
  deformMeshLBS,
  FB_H,
  FB_W,
  maxBoundX,
  maxBoundY,
  minBoundX,
  minBoundY,
  numTris,
  numVerts,
  rasterizeDeformedMesh,
  rasterPixels,
  restPos,
} from "./skinning";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

const katMat4 = new StaticArray<f32>(16);
const katNorm3 = new StaticArray<f32>(9);

function verifyKats(): bool {
  // KAT 1: At rest bind pose, every skinMat[j] == Identity and deformed positions == rest positions
  evalSkeletonPose(0.0, false);
  for (let j: i32 = 0; j < NUM_JOINTS; j++) {
    const off = j * 16;
    for (let c: i32 = 0; c < 4; c++) {
      for (let r: i32 = 0; r < 4; r++) {
        const expected: f32 = c == r ? 1.0 : 0.0;
        if (Mathf.abs(unchecked(skinMat[off + c * 4 + r]) - expected) > 1e-4) {
          return false;
        }
      }
    }
  }

  deformMeshLBS();
  for (let v: i32 = 0; v < numVerts; v++) {
    const v3 = v * 3;
    const v4 = v * 4;
    if (
      Mathf.abs(unchecked(defPos[v3 + 0]) - unchecked(restPos[v3 + 0])) > 1e-4 ||
      Mathf.abs(unchecked(defPos[v3 + 1]) - unchecked(restPos[v3 + 1])) > 1e-4 ||
      Mathf.abs(unchecked(defPos[v3 + 2]) - unchecked(restPos[v3 + 2])) > 1e-4
    ) {
      return false;
    }
    const wsum =
      unchecked(boneWeight[v4 + 0]) +
      unchecked(boneWeight[v4 + 1]) +
      unchecked(boneWeight[v4 + 2]) +
      unchecked(boneWeight[v4 + 3]);
    if (Mathf.abs(wsum - 1.0) > 1e-4) {
      return false;
    }
  }

  // KAT 2: Non-uniform scale (2.0, 0.5, 1.5) normal inverse-transpose preserves dot(M*t, N_it*n) == 0
  mat4FromTRS(katMat4, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.0, 0.5, 1.5);
  mat3NormalFromMat4(katNorm3, 0, katMat4, 0);
  // Original tangent t = (1, 1, 0), normal n = (-1, 1, 0) (orthogonal: t.n == 0)
  const tx = unchecked(katMat4[0]) * 1.0 + unchecked(katMat4[4]) * 1.0;
  const ty = unchecked(katMat4[1]) * 1.0 + unchecked(katMat4[5]) * 1.0;
  const nx = unchecked(katNorm3[0]) * -1.0 + unchecked(katNorm3[3]) * 1.0;
  const ny = unchecked(katNorm3[1]) * -1.0 + unchecked(katNorm3[4]) * 1.0;
  if (Mathf.abs(tx * nx + ty * ny) > 1e-5) {
    return false;
  }

  return true;
}

export function benchmark(): u64 {
  initSkeleton();
  buildArticulatedMesh();

  if (!verifyKats()) {
    return 0xDEAD0008;
  }

  let checksum: u64 = 14695981039346656037;
  checksum = mix64(checksum, <u64>numVerts);
  checksum = mix64(checksum, <u64>numTris);

  const numFrames: i32 = 8;
  for (let f: i32 = 0; f < numFrames; f++) {
    const phase: f32 = <f32>f * 0.78539816; // pi/4 increments
    evalSkeletonPose(phase, true);
    deformMeshLBS();
    rasterizeDeformedMesh(<f32>f * 0.35);

    checksum = mix64(checksum, <u64><i64>Mathf.round(minBoundX * 1024.0));
    checksum = mix64(checksum, <u64><i64>Mathf.round(maxBoundX * 1024.0));
    checksum = mix64(checksum, <u64><i64>Mathf.round(minBoundY * 1024.0));
    checksum = mix64(checksum, <u64><i64>Mathf.round(maxBoundY * 1024.0));
    checksum = mix64(checksum, <u64>rasterPixels);

    for (let v: i32 = 0; v < numVerts; v += 8) {
      const v3 = v * 3;
      const qx = <u64><i64>Mathf.round(unchecked(defPos[v3 + 0]) * 1024.0);
      const qy = <u64><i64>Mathf.round(unchecked(defPos[v3 + 1]) * 1024.0);
      const qz = <u64><i64>Mathf.round(unchecked(defPos[v3 + 2]) * 1024.0);
      const qnx = <u64><i64>Mathf.round(unchecked(defNorm[v3 + 0]) * 512.0);
      checksum = mix64(checksum, (qx << 32) ^ (qy << 16) ^ qz ^ qnx);
    }

    const totalBytes = FB_W * FB_H * 4;
    for (let p: i32 = 0; p < totalBytes; p += 16) {
      const packed =
        (<u64>unchecked(colorBuf[p + 0]) << 24) |
        (<u64>unchecked(colorBuf[p + 1]) << 16) |
        (<u64>unchecked(colorBuf[p + 2]) << 8) |
        <u64>unchecked(colorBuf[p + 3]);
      checksum = mix64(checksum, packed);
    }
  }

  return checksum;
}
