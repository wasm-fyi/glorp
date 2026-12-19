import { spatialSelfAttention } from "./attention";
import {
  addResidualSimd,
  concatChannels,
  conv1x1AddSimd,
  conv3x3Simd,
  groupNormSiLU,
  maxPool2x2,
  upsampleNearest2x2,
} from "./layers";

export const GRID_H: i32 = 32;
export const GRID_W: i32 = 32;
export const IN_C: i32 = 4;

// Static buffers for feature maps and skip pyramid
const MAX_ACT_FLOATS: i32 = 96 * 16 * 16 + 48 * 32 * 32; // plenty (> 73k floats)
export const INPUT_PTR: usize = memory.data(IN_C * GRID_H * GRID_W * 4);
export const BUF_A: usize = memory.data(MAX_ACT_FLOATS * 4);
export const BUF_B: usize = memory.data(MAX_ACT_FLOATS * 4);
export const BUF_TMP: usize = memory.data(MAX_ACT_FLOATS * 4);
export const SKIP0_PTR: usize = memory.data(16 * 32 * 32 * 4);
export const SKIP1_PTR: usize = memory.data(32 * 16 * 16 * 4);
export const ATTN_QKV_PTR: usize = memory.data(3 * 64 * 8 * 8 * 4);
export const ATTN_OUT_PTR: usize = memory.data(64 * 8 * 8 * 4);
export const ATTN_SCORES_PTR: usize = memory.data(64 * 4);

// Weight arena (~260k floats = ~1.04 MB)
const WEIGHT_ARENA_FLOATS: i32 = 280000;
const WEIGHT_ARENA: usize = memory.data(WEIGHT_ARENA_FLOATS * 4);

class WeightAllocator {
  cursor: usize = WEIGHT_ARENA;
  prngState: u64 = 0x123456789ABCDEF0;

  reset(seed: u64): void {
    this.cursor = WEIGHT_ARENA;
    this.prngState = seed;
  }

  @inline
  nextRand(): f32 {
    this.prngState += 0x9E3779B97F4A7C15;
    let z = this.prngState;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z = z ^ (z >> 31);
    return (<f32>(<u32>(z >> 40)) / 16777216.0) * 2.0 - 1.0;
  }

  allocWeights(count: i32, scale: f32): usize {
    const ptr = this.cursor;
    for (let i: i32 = 0; i < count; i++) {
      store<f32>(ptr + (<usize>i << 2), this.nextRand() * scale);
    }
    this.cursor += <usize>count << 2;
    return ptr;
  }

  allocOnes(count: i32): usize {
    const ptr = this.cursor;
    for (let i: i32 = 0; i < count; i++) {
      store<f32>(ptr + (<usize>i << 2), 1.0 + 0.05 * this.nextRand());
    }
    this.cursor += <usize>count << 2;
    return ptr;
  }

  allocZeros(count: i32, jitter: f32): usize {
    const ptr = this.cursor;
    for (let i: i32 = 0; i < count; i++) {
      store<f32>(ptr + (<usize>i << 2), jitter * this.nextRand());
    }
    this.cursor += <usize>count << 2;
    return ptr;
  }
}

class DoubleConvWeights {
  g1: usize = 0;
  b1: usize = 0;
  w1: usize = 0;
  cb1: usize = 0;
  g2: usize = 0;
  b2: usize = 0;
  w2: usize = 0;
  cb2: usize = 0;
  skipW: usize = 0;
  inC: i32 = 0;
  outC: i32 = 0;

  init(wa: WeightAllocator, inC: i32, outC: i32): void {
    this.inC = inC;
    this.outC = outC;
    const s1 = Mathf.sqrt(2.0 / <f32>(inC * 9));
    const s2 = Mathf.sqrt(2.0 / <f32>(outC * 9));
    this.g1 = wa.allocOnes(inC);
    this.b1 = wa.allocZeros(inC, 0.02);
    this.w1 = wa.allocWeights(outC * inC * 9, s1);
    this.cb1 = wa.allocZeros(outC, 0.02);

    this.g2 = wa.allocOnes(outC);
    this.b2 = wa.allocZeros(outC, 0.02);
    this.w2 = wa.allocWeights(outC * outC * 9, s2);
    this.cb2 = wa.allocZeros(outC, 0.02);

    if (inC != outC) {
      this.skipW = wa.allocWeights(outC * inC, Mathf.sqrt(1.0 / <f32>inC));
    } else {
      this.skipW = 0;
    }
  }

  forward(srcPtr: usize, dstPtr: usize, h: i32, w: i32, groupsIn: i32, groupsOut: i32): void {
    const hw = h * w;
    // GN1 + SiLU -> BUF_TMP -> Conv1 -> dstPtr
    groupNormSiLU(srcPtr, BUF_TMP, this.g1, this.b1, this.inC, hw, groupsIn);
    conv3x3Simd(BUF_TMP, dstPtr, this.w1, this.cb1, this.inC, this.outC, h, w);
    // GN2 + SiLU -> BUF_TMP -> Conv2 -> BUF_TMP2? Copy dstPtr via GN2 into BUF_TMP, then conv3x3 into dstPtr
    groupNormSiLU(dstPtr, BUF_TMP, this.g2, this.b2, this.outC, hw, groupsOut);
    conv3x3Simd(BUF_TMP, dstPtr, this.w2, this.cb2, this.outC, this.outC, h, w);

    if (this.skipW != 0) {
      conv1x1AddSimd(srcPtr, dstPtr, this.skipW, 0, this.inC, this.outC, hw, true);
    } else {
      addResidualSimd(dstPtr, srcPtr, this.outC * hw);
    }
  }
}

const enc0 = new DoubleConvWeights();
const enc1 = new DoubleConvWeights();
const mid0 = new DoubleConvWeights();
const mid1 = new DoubleConvWeights();
const dec1 = new DoubleConvWeights();
const dec0 = new DoubleConvWeights();

let attnGamma: usize = 0;
let attnBeta: usize = 0;
let attnQkvW: usize = 0;
let attnQkvB: usize = 0;
let attnProjW: usize = 0;
let attnProjB: usize = 0;

let outGamma: usize = 0;
let outBeta: usize = 0;
let outConvW: usize = 0;
let outConvB: usize = 0;

export function initUNetWeights(seed: u64): void {
  const wa = new WeightAllocator();
  wa.reset(seed);

  enc0.init(wa, 4, 16);
  enc1.init(wa, 16, 32);
  mid0.init(wa, 32, 64);

  attnGamma = wa.allocOnes(64);
  attnBeta = wa.allocZeros(64, 0.02);
  attnQkvW = wa.allocWeights(64 * 192, 0.125);
  attnQkvB = wa.allocZeros(192, 0.01);
  attnProjW = wa.allocWeights(64 * 64, 0.125);
  attnProjB = wa.allocZeros(64, 0.01);

  mid1.init(wa, 64, 64);
  dec1.init(wa, 96, 32);
  dec0.init(wa, 48, 16);

  outGamma = wa.allocOnes(16);
  outBeta = wa.allocZeros(16, 0.02);
  outConvW = wa.allocWeights(4 * 16, 0.25);
  outConvB = wa.allocZeros(4, 0.01);
}

export function runUNetForward(): void {
  // Encoder Level 0: 4x32x32 -> 16x32x32 -> save SKIP0 -> MaxPool -> 16x16x16
  enc0.forward(INPUT_PTR, SKIP0_PTR, 32, 32, 2, 4);
  maxPool2x2(SKIP0_PTR, BUF_A, 16, 32, 32);

  // Encoder Level 1: 16x16x16 -> 32x16x16 -> save SKIP1 -> MaxPool -> 32x8x8
  enc1.forward(BUF_A, SKIP1_PTR, 16, 16, 4, 4);
  maxPool2x2(SKIP1_PTR, BUF_A, 32, 16, 16);

  // Bottleneck: DoubleConv(32->64) -> Spatial Self-Attention(64, 4 heads) -> DoubleConv(64->64) @ 8x8
  mid0.forward(BUF_A, BUF_B, 8, 8, 4, 8);
  spatialSelfAttention(
    BUF_B,
    BUF_A,
    BUF_TMP,
    ATTN_QKV_PTR,
    ATTN_OUT_PTR,
    attnGamma,
    attnBeta,
    attnQkvW,
    attnQkvB,
    attnProjW,
    attnProjB,
    64,
    64,
    4,
    ATTN_SCORES_PTR
  );
  mid1.forward(BUF_A, BUF_B, 8, 8, 8, 8);

  // Decoder Level 1: Upsample(64x8x8 -> 64x16x16) -> Concat(64, SKIP1=32 -> 96) -> DoubleConv(96->32)
  upsampleNearest2x2(BUF_B, BUF_A, 64, 8, 8);
  concatChannels(BUF_A, SKIP1_PTR, BUF_B, 64, 32, 16 * 16);
  dec1.forward(BUF_B, BUF_A, 16, 16, 8, 4);

  // Decoder Level 0: Upsample(32x16x16 -> 32x32x32) -> Concat(32, SKIP0=16 -> 48) -> DoubleConv(48->16)
  upsampleNearest2x2(BUF_A, BUF_B, 32, 16, 16);
  concatChannels(BUF_B, SKIP0_PTR, BUF_A, 32, 16, 32 * 32);
  dec0.forward(BUF_A, BUF_B, 32, 32, 8, 4);

  // Output Head: GroupNorm + SiLU -> Conv1x1(16->4) + input residual -> BUF_A
  groupNormSiLU(BUF_B, BUF_TMP, outGamma, outBeta, 16, 32 * 32, 4);
  conv1x1AddSimd(BUF_TMP, BUF_A, outConvW, outConvB, 16, 4, 32 * 32, false);
  addResidualSimd(BUF_A, INPUT_PTR, 4 * 32 * 32);
}
