import "./abort";
import { arenaReset, Rng } from "./arena";
import { batchNorm3dLeakyRelu, conv3d } from "./conv3d";
import { globalAvgPool3dAndLinear, maxPool3d2x2x2, r2Plus1dBlock } from "./layers";
import { allocWeightsF32, fillCtVoxelTensor, fillVideoClipTensor, Tensor5D } from "./tensor5d";

function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function quantizeF32(v: f32, scale: f32): u64 {
  const s = <f64>v * <f64>scale;
  const r: i64 = s >= 0.0 ? <i64>(s + 0.5) : <i64>(s - 0.5);
  return <u64>r;
}

function hashTensor(h0: u64, t: Tensor5D, stride: i32): u64 {
  let h = mix64(h0, <u64>t.size);
  for (let i: i32 = 0; i < t.size; i += stride) {
    const v = load<f32>(t.ptr + <usize>(i << 2));
    h = mix64(h, quantizeF32(v, 10000.0));
  }
  return h;
}

function runVideoActionPipeline(h0: u64): u64 {
  const rng = new Rng(0x3D51_A710_2026_0001);
  // 12-frame 16x16 4-channel clip
  const clip = new Tensor5D(1, 4, 12, 16, 16);
  fillVideoClipTensor(clip, rng);

  // Stem 3x3x3 Conv3D: 4 -> 8
  const wStem = allocWeightsF32(8 * 4 * 27, rng, 0.0625);
  const bStem = allocWeightsF32(8, rng, 0.03125);
  const gStem = allocWeightsF32(8, rng, 0.125);
  for (let i: i32 = 0; i < 8; i++) {
    store<f32>(gStem + <usize>(i << 2), 0.75 + load<f32>(gStem + <usize>(i << 2)) * 0.25);
  }
  const betaStem = allocWeightsF32(8, rng, 0.03125);

  const f1 = conv3d(clip, wStem, bStem, 8, 3, 3, 3, 1, 1, 1, 1, 1, 1);
  batchNorm3dLeakyRelu(f1, gStem, betaStem, 0.125);

  // R(2+1)D Spatiotemporal Residual Block
  const f2 = r2Plus1dBlock(f1, rng);

  // Spatiotemporal 3x3x3 stride-2 downsampling: 8 -> 12 -> (1, 12, 6, 8, 8)
  const wDown = allocWeightsF32(12 * 8 * 27, rng, 0.046875);
  const bDown = allocWeightsF32(12, rng, 0.03125);
  const f3 = conv3d(f2, wDown, bDown, 12, 3, 3, 3, 1, 1, 1, 2, 2, 2);

  // 2x2x2 MaxPool3D -> (1, 12, 3, 4, 4)
  const f4 = maxPool3d2x2x2(f3);

  // Global AvgPool3D + Linear + Softmax (8 action classes)
  const probs = globalAvgPool3dAndLinear(f4, 8, rng);

  let h = hashTensor(h0, f2, 7);
  h = hashTensor(h, f4, 3);
  for (let k: i32 = 0; k < 8; k++) {
    const probPtr = probs + <usize>(k << 2);
    h = mix64(h, quantizeF32(load<f32>(probPtr), 100000.0));
  }
  return h;
}

function runMedicalCtPipeline(h0: u64): u64 {
  const rng = new Rng(0xC73D_0002_9988_7766);
  // 16x16x16 2-channel CT volume
  const vol = new Tensor5D(1, 2, 16, 16, 16);
  fillCtVoxelTensor(vol, rng);

  // Stage 1: 3x3x3 Conv3D: 2 -> 6
  const w1 = allocWeightsF32(6 * 2 * 27, rng, 0.0625);
  const b1 = allocWeightsF32(6, rng, 0.03125);
  const g1 = allocWeightsF32(6, rng, 0.125);
  for (let i: i32 = 0; i < 6; i++) {
    store<f32>(g1 + <usize>(i << 2), 0.75 + load<f32>(g1 + <usize>(i << 2)) * 0.25);
  }
  const beta1 = allocWeightsF32(6, rng, 0.03125);
  const s1 = conv3d(vol, w1, b1, 6, 3, 3, 3, 1, 1, 1, 1, 1, 1);
  batchNorm3dLeakyRelu(s1, g1, beta1, 0.125);

  // 2x2x2 MaxPool -> (1, 6, 8, 8, 8)
  const p1 = maxPool3d2x2x2(s1);

  // Stage 2: 3x3x3 Conv3D: 6 -> 10
  const w2 = allocWeightsF32(10 * 6 * 27, rng, 0.046875);
  const b2 = allocWeightsF32(10, rng, 0.03125);
  const s2 = conv3d(p1, w2, b2, 10, 3, 3, 3, 1, 1, 1, 1, 1, 1);

  // 1x1x1 Voxel Segmentation Head: 10 -> 4 tissue classes
  const wSeg = allocWeightsF32(4 * 10 * 1, rng, 0.125);
  const bSeg = allocWeightsF32(4, rng, 0.03125);
  const seg = conv3d(s2, wSeg, bSeg, 4, 1, 1, 1, 0, 0, 0, 1, 1, 1);

  // Compute argmax tissue class histogram across 8x8x8 = 512 coarse voxels
  const counts = StaticArray.fromArray<i32>([0, 0, 0, 0]);
  for (let di: i32 = 0; di < seg.d; di++) {
    for (let hi: i32 = 0; hi < seg.h; hi++) {
      for (let wi: i32 = 0; wi < seg.w; wi++) {
        let bestC: i32 = 0;
        let bestV = seg.get(0, 0, di, hi, wi);
        for (let ci: i32 = 1; ci < 4; ci++) {
          const v = seg.get(0, ci, di, hi, wi);
          if (v > bestV) {
            bestV = v;
            bestC = ci;
          }
        }
        counts[bestC] += 1;
      }
    }
  }

  let h = hashTensor(h0, seg, 5);
  for (let ci: i32 = 0; ci < 4; ci++) {
    h = mix64(h, <u64>counts[ci]);
  }
  return h;
}

export function benchmark(): u64 {
  arenaReset();
  let h: u64 = 0xCBF29CE484222325;
  h = runVideoActionPipeline(h);
  arenaReset();
  h = runMedicalCtPipeline(h);
  return h;
}
