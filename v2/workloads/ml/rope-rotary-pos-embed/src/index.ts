import "./abort";
import {
  applyRopeInterleaved,
  applyRopeNeoX,
  buildRopeTables,
  HEAD_DIM,
  K_PTR,
  N_HEADS,
  Q_PTR,
  SEQ_LEN,
} from "./rope";

@inline
function fnv1a64(h: u64, val: u64): u64 {
  let x = h ^ val;
  x *= 1099511628211;
  return x;
}

function initTensors(): void {
  let state: u64 = 0x9E3779B97F4A7C15;
  const total: i32 = SEQ_LEN * N_HEADS * HEAD_DIM;
  for (let i: i32 = 0; i < total; i++) {
    state += 0x9E3779B97F4A7C15;
    let z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z = z ^ (z >> 31);

    const qVal: f32 = (<f32>(<u32>(z >> 40)) / 16777216.0) * 2.0 - 1.0;
    const kVal: f32 = (<f32>(<u32>((z >> 16) & 0xFFFFFF)) / 16777216.0) * 2.0 - 1.0;
    const off: usize = <usize>i << 2;
    store<f32>(Q_PTR + off, qVal);
    store<f32>(K_PTR + off, kVal);
  }
}

function hashAttentionAndTensors(hIn: u64): u64 {
  let h = hIn;
  const invSqrtD: f32 = 1.0 / Mathf.sqrt(<f32>HEAD_DIM);

  // Compute head-0 & head-3 Q*K^T attention logits across selected query/key offsets
  for (let qPos: i32 = 0; qPos < SEQ_LEN; qPos += 8) {
    for (let kPos: i32 = 0; kPos <= qPos; kPos += 8) {
      let accVec = f32x4.splat(0.0);
      const qOffBase: usize = Q_PTR + (<usize>((qPos * N_HEADS + 3) * HEAD_DIM) << 2);
      const kOffBase: usize = K_PTR + (<usize>((kPos * N_HEADS + 3) * HEAD_DIM) << 2);
      for (let d: i32 = 0; d < HEAD_DIM; d += 4) {
        const off: usize = <usize>d << 2;
        accVec = f32x4.add(accVec, f32x4.mul(v128.load(qOffBase + off), v128.load(kOffBase + off)));
      }
      const dot =
        (f32x4.extract_lane(accVec, 0) +
          f32x4.extract_lane(accVec, 1) +
          f32x4.extract_lane(accVec, 2) +
          f32x4.extract_lane(accVec, 3)) *
        invSqrtD;
      const qDot: i32 = <i32>Mathf.round(Mathf.min(Mathf.max(dot * 1024.0, -1000000.0), 1000000.0));
      h = fnv1a64(h, <u64>(<u32>qDot));
    }
  }

  // Quantize rotated Q and K tensors using Wasm2 i32x4.trunc_sat_f32x4_s
  const total: i32 = SEQ_LEN * N_HEADS * HEAD_DIM;
  const vScale = f32x4.splat(4096.0);
  const vMin = f32x4.splat(-1000000.0);
  const vMax = f32x4.splat(1000000.0);

  for (let i: i32 = 0; i < total; i += 4) {
    const off: usize = <usize>i << 2;
    const qv = i32x4.trunc_sat_f32x4_s(f32x4.min(f32x4.max(f32x4.mul(v128.load(Q_PTR + off), vScale), vMin), vMax));
    const kv = i32x4.trunc_sat_f32x4_s(f32x4.min(f32x4.max(f32x4.mul(v128.load(K_PTR + off), vScale), vMin), vMax));

    const qLo: u64 = <u64>(<u32>i32x4.extract_lane(qv, 0)) | (<u64>(<u32>i32x4.extract_lane(qv, 1)) << 32);
    const qHi: u64 = <u64>(<u32>i32x4.extract_lane(qv, 2)) | (<u64>(<u32>i32x4.extract_lane(qv, 3)) << 32);
    const kLo: u64 = <u64>(<u32>i32x4.extract_lane(kv, 0)) | (<u64>(<u32>i32x4.extract_lane(kv, 1)) << 32);
    const kHi: u64 = <u64>(<u32>i32x4.extract_lane(kv, 2)) | (<u64>(<u32>i32x4.extract_lane(kv, 3)) << 32);
    h = fnv1a64(h, qLo ^ kHi);
    h = fnv1a64(h, qHi ^ kLo);
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Phase 1: GPT-NeoX half-split RoPE with YaRN context extension (4x scaling)
  initTensors();
  const mscale1 = buildRopeTables(10000.0, 2.0, 4.0, 32.0);
  applyRopeNeoX(Q_PTR);
  applyRopeNeoX(K_PTR);
  h = fnv1a64(h, <u64>(<u32><i32>(mscale1 * 10000.0)));
  h = hashAttentionAndTensors(h);

  // Phase 2: Interleaved LLaMA-3 RoPE with NTK-aware base=500000
  initTensors();
  const mscale2 = buildRopeTables(500000.0, 4.0, 2.0, 64.0);
  applyRopeInterleaved(Q_PTR);
  applyRopeInterleaved(K_PTR);
  h = fnv1a64(h, <u64>(<u32><i32>(mscale2 * 10000.0)));
  h = hashAttentionAndTensors(h);

  return h;
}
