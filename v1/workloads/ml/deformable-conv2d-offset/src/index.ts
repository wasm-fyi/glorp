import { seedRng, fillWeights, mix64, quantizeF32 } from "./math_rng";
import { groupNormSilu, avgPool2x2 } from "./std_conv";
import {
  predictOffsetsAndMasks,
  deformConv2dForward,
  deformConv2dBackwardOffsets
} from "./deform_conv";
import { verifyDcnInvariants } from "./verify_dcn";

// Stage 1: C1=16, H1=24, W1=24
const C1: i32 = 16;
const H1: i32 = 24;
const W1: i32 = 24;
const HW1: i32 = H1 * W1;

// Stage 2: C2=24, H2=12, W2=12
const C2: i32 = 24;
const H2: i32 = 12;
const W2: i32 = 12;
const HW2: i32 = H2 * W2;

// Static linear-memory arena (zero heap allocations)
const BUF_FEAT_A: usize = memory.data(C2 * HW1 * 4);
const BUF_FEAT_B: usize = memory.data(C2 * HW1 * 4);
const BUF_POOL: usize = memory.data(C1 * HW2 * 4);
const BUF_OFF: usize = memory.data(27 * HW1 * 4);
const BUF_SAMPLED: usize = memory.data(C2 * 9 * HW1 * 4);
const BUF_DOUT: usize = memory.data(C2 * HW2 * 4);
const BUF_DIN: usize = memory.data(C1 * HW2 * 4);
const BUF_DOFF: usize = memory.data(27 * HW2 * 4);

// Learned weights & biases
const W_OFF1: usize = memory.data(27 * C1 * 9 * 4);
const B_OFF1: usize = memory.data(27 * 4);
const W_DCN1: usize = memory.data(C1 * C1 * 9 * 4);
const B_DCN1: usize = memory.data(C1 * 4);

const W_OFF2: usize = memory.data(27 * C1 * 9 * 4);
const B_OFF2: usize = memory.data(27 * 4);
const W_DCN2: usize = memory.data(C2 * C1 * 9 * 4);
const B_DCN2: usize = memory.data(C2 * 4);

const W_OFF3: usize = memory.data(27 * C2 * 9 * 4);
const B_OFF3: usize = memory.data(27 * 4);
const W_DCN3: usize = memory.data(C2 * C2 * 9 * 4);
const B_DCN3: usize = memory.data(C2 * 4);

function initSyntheticFeatureMap(ptr: usize, c: i32, h: i32, w: i32, seedOffset: i32): void {
  const hw = h * w;
  for (let ch: i32 = 0; ch < c; ch++) {
    const base = ptr + <usize>(ch * hw << 2);
    const freqY: f32 = 0.25 + 0.04 * <f32>ch;
    const freqX: f32 = 0.31 + 0.03 * <f32>(ch + seedOffset);
    for (let y: i32 = 0; y < h; y++) {
      for (let x: i32 = 0; x < w; x++) {
        const v =
          Mathf.sin(<f32>y * freqY + <f32>seedOffset) *
          Mathf.cos(<f32>x * freqX - 0.2 * <f32>ch) +
          0.2 * Mathf.cos(<f32>(x + y) * 0.17);
        store<f32>(base + <usize>((y * w + x) << 2), v);
      }
    }
  }
}

export function benchmark(): u64 {
  if (!verifyDcnInvariants()) return 0xDEAD0001;

  seedRng(0xDCA0_2D00_4E2A_1107);
  fillWeights(W_OFF1, 27 * C1 * 9, 0.06);
  fillWeights(B_OFF1, 27, 0.15);
  fillWeights(W_DCN1, C1 * C1 * 9, 0.08);
  fillWeights(B_DCN1, C1, 0.05);

  fillWeights(W_OFF2, 27 * C1 * 9, 0.06);
  fillWeights(B_OFF2, 27, 0.15);
  fillWeights(W_DCN2, C2 * C1 * 9, 0.07);
  fillWeights(B_DCN2, C2, 0.05);

  fillWeights(W_OFF3, 27 * C2 * 9, 0.05);
  fillWeights(B_OFF3, 27, 0.12);
  fillWeights(W_DCN3, C2 * C2 * 9, 0.06);
  fillWeights(B_DCN3, C2, 0.05);

  let digest: u64 = 0xcbf29ce484222325;

  for (let sample: i32 = 0; sample < 2; sample++) {
    initSyntheticFeatureMap(BUF_FEAT_A, C1, H1, W1, sample);

    // Block 1: Residual DCNv2 (16 -> 16 @ 24x24)
    predictOffsetsAndMasks(BUF_FEAT_A, W_OFF1, B_OFF1, BUF_OFF, C1, H1, W1, 3.0);
    deformConv2dForward(BUF_FEAT_A, W_DCN1, B_DCN1, BUF_OFF, BUF_FEAT_B, BUF_SAMPLED, C1, C1, H1, W1);
    groupNormSilu(BUF_FEAT_B, C1, H1, W1, 4);
    for (let i: i32 = 0; i < C1 * HW1; i++) {
      const off = <usize>(i << 2);
      store<f32>(BUF_FEAT_B + off, load<f32>(BUF_FEAT_B + off) + load<f32>(BUF_FEAT_A + off));
    }

    // Downsample 24x24 -> 12x12
    avgPool2x2(BUF_FEAT_B, BUF_POOL, C1, H1, W1);

    // Block 2: DCNv2 channel expansion (16 -> 24 @ 12x12)
    predictOffsetsAndMasks(BUF_POOL, W_OFF2, B_OFF2, BUF_OFF, C1, H2, W2, 2.5);
    deformConv2dForward(BUF_POOL, W_DCN2, B_DCN2, BUF_OFF, BUF_FEAT_A, BUF_SAMPLED, C1, C2, H2, W2);
    groupNormSilu(BUF_FEAT_A, C2, H2, W2, 4);

    // Also compute analytical offset & mask gradients for Block 2 on synthetic upstream loss
    if (sample == 0) {
      for (let i: i32 = 0; i < C2 * HW2; i++) {
        store<f32>(BUF_DOUT + <usize>(i << 2), 0.1 * load<f32>(BUF_FEAT_A + <usize>(i << 2)));
      }
      deformConv2dBackwardOffsets(
        BUF_POOL,
        W_DCN2,
        BUF_OFF,
        BUF_DOUT,
        BUF_DIN,
        BUF_DOFF,
        C1,
        C2,
        H2,
        W2
      );
      for (let i: i32 = 0; i < 27 * HW2; i += 5) {
        digest = mix64(digest, quantizeF32(load<f32>(BUF_DOFF + <usize>(i << 2))));
      }
    }

    // Block 3: Residual DCNv2 (24 -> 24 @ 12x12)
    predictOffsetsAndMasks(BUF_FEAT_A, W_OFF3, B_OFF3, BUF_OFF, C2, H2, W2, 2.0);
    deformConv2dForward(BUF_FEAT_A, W_DCN3, B_DCN3, BUF_OFF, BUF_FEAT_B, BUF_SAMPLED, C2, C2, H2, W2);
    groupNormSilu(BUF_FEAT_B, C2, H2, W2, 4);
    for (let i: i32 = 0; i < C2 * HW2; i++) {
      const off = <usize>(i << 2);
      store<f32>(BUF_FEAT_B + off, load<f32>(BUF_FEAT_B + off) + load<f32>(BUF_FEAT_A + off));
    }

    // Global average pool per channel & hash spatial + pooled features
    for (let ch: i32 = 0; ch < C2; ch++) {
      let sum: f32 = 0.0;
      const base = BUF_FEAT_B + <usize>(ch * HW2 << 2);
      for (let i: i32 = 0; i < HW2; i++) {
        sum += load<f32>(base + <usize>(i << 2));
      }
      digest = mix64(digest, quantizeF32(sum / <f32>HW2));
    }
    for (let i: i32 = 0; i < 27 * HW2; i += 7) {
      digest = mix64(digest, quantizeF32(load<f32>(BUF_OFF + <usize>(i << 2))));
    }
  }

  return digest;
}
