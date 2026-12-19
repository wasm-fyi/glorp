import { seedRng, fillWeights, zeroBuffer } from "./math_rng";
import { conv2d3x3 } from "./std_conv";
import { deformConv2dForward, deformConv2dBackwardOffsets } from "./deform_conv";

const KC: i32 = 4;
const KH: i32 = 6;
const KW: i32 = 6;
const KHW: i32 = KH * KW;

const KAT_IN: usize = memory.data(KC * KHW * 4);
const KAT_W: usize = memory.data(KC * KC * 9 * 4);
const KAT_B: usize = memory.data(KC * 4);
const KAT_OFF: usize = memory.data(27 * KHW * 4);
const KAT_SAMPLED: usize = memory.data(KC * 9 * KHW * 4);
const KAT_OUT_STD: usize = memory.data(KC * KHW * 4);
const KAT_OUT_DCN: usize = memory.data(KC * KHW * 4);
const KAT_OUT_P: usize = memory.data(KC * KHW * 4);
const KAT_OUT_M: usize = memory.data(KC * KHW * 4);
const KAT_DOUT: usize = memory.data(KC * KHW * 4);
const KAT_DIN: usize = memory.data(KC * KHW * 4);
const KAT_DOFF: usize = memory.data(27 * KHW * 4);

function sumWeightedOut(outPtr: usize, dOutPtr: usize, total: i32): f32 {
  let s: f32 = 0.0;
  for (let i: i32 = 0; i < total; i++) {
    const off = <usize>(i << 2);
    s += load<f32>(outPtr + off) * load<f32>(dOutPtr + off);
  }
  return s;
}

export function verifyDcnInvariants(): bool {
  seedRng(0xDC22_0001_0001);
  fillWeights(KAT_IN, KC * KHW, 1.0);
  fillWeights(KAT_W, KC * KC * 9, 0.25);
  fillWeights(KAT_B, KC, 0.1);
  fillWeights(KAT_DOUT, KC * KHW, 0.5);

  // 1. Zero-offset & unit-mask DCNv2 must equal standard Conv2D
  zeroBuffer(KAT_OFF, 18 * KHW);
  for (let i: i32 = 18 * KHW; i < 27 * KHW; i++) {
    store<f32>(KAT_OFF + <usize>(i << 2), 1.0);
  }

  conv2d3x3(KAT_IN, KAT_W, KAT_B, KAT_OUT_STD, KC, KC, KH, KW);
  deformConv2dForward(KAT_IN, KAT_W, KAT_B, KAT_OFF, KAT_OUT_DCN, KAT_SAMPLED, KC, KC, KH, KW);

  for (let i: i32 = 0; i < KC * KHW; i++) {
    const diff = Mathf.abs(
      load<f32>(KAT_OUT_STD + <usize>(i << 2)) - load<f32>(KAT_OUT_DCN + <usize>(i << 2))
    );
    if (diff > 1e-4) return false;
  }

  // 2. Finite-difference gradient check on non-integer fractional offsets & masks
  for (let k: i32 = 0; k < 18; k++) {
    const base = KAT_OFF + <usize>(k * KHW << 2);
    for (let i: i32 = 0; i < KHW; i++) {
      store<f32>(base + <usize>(i << 2), 0.37 * Mathf.sin(<f32>(k * 7 + i) * 0.41));
    }
  }
  for (let k: i32 = 18; k < 27; k++) {
    const base = KAT_OFF + <usize>(k * KHW << 2);
    for (let i: i32 = 0; i < KHW; i++) {
      store<f32>(base + <usize>(i << 2), 0.65);
    }
  }

  deformConv2dBackwardOffsets(
    KAT_IN,
    KAT_W,
    KAT_OFF,
    KAT_DOUT,
    KAT_DIN,
    KAT_DOFF,
    KC,
    KC,
    KH,
    KW
  );

  // Check analytical gradients at interior tap (k=4, y=2, x=3) for dy, dx, and mask
  const testIdx = 2 * KW + 3;
  const eps: f32 = 1e-3;
  const checkChans = memory.data<i32>([4, 9 + 4, 18 + 4]);
  for (let c: i32 = 0; c < 3; c++) {
    const ch = load<i32>(checkChans + <usize>(c << 2));
    const pOff = KAT_OFF + <usize>((ch * KHW + testIdx) << 2);
    const orig = load<f32>(pOff);

    store<f32>(pOff, orig + eps);
    deformConv2dForward(KAT_IN, KAT_W, KAT_B, KAT_OFF, KAT_OUT_P, KAT_SAMPLED, KC, KC, KH, KW);
    const lp = sumWeightedOut(KAT_OUT_P, KAT_DOUT, KC * KHW);

    store<f32>(pOff, orig - eps);
    deformConv2dForward(KAT_IN, KAT_W, KAT_B, KAT_OFF, KAT_OUT_M, KAT_SAMPLED, KC, KC, KH, KW);
    const lm = sumWeightedOut(KAT_OUT_M, KAT_DOUT, KC * KHW);

    store<f32>(pOff, orig);
    const fdGrad = (lp - lm) / (2.0 * eps);
    const anaGrad = load<f32>(KAT_DOFF + <usize>((ch * KHW + testIdx) << 2));
    if (Mathf.abs(fdGrad - anaGrad) > 5e-3) return false;
  }

  return true;
}
