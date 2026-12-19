import {
  BLOCK_SIZE,
  BLOCKS_X,
  DIR_PTR,
  HIST8_PTR,
  LINE_COUNT_PTR,
  PAD,
  PARTIAL_PTR,
  SRC_PTR,
  STRIDE,
  VAR_PTR,
} from "./arena";

// 8 CDEF-style directions mapped onto an 8x8 block:
// Angle k in 0..7: 0°(H), 22.5°, 45°, 67.5°, 90°(V), 112.5°, 135°, 157.5°
// Line index formula: bin = ((y * ay[d] + x * ax[d]) >> 1) + offset[d]
const AX: StaticArray<i32> = [0, 1, 2, 2, 2, 2, 2, 1];
const AY: StaticArray<i32> = [2, 2, 2, 1, 0, -1, -2, -2];
const BIN_OFF: StaticArray<i32> = [0, 0, 0, 0, 0, 4, 7, 7];

@inline
function loadSrc(x: i32, y: i32): i32 {
  return load<i32>(SRC_PTR + <usize>(((y + PAD) * STRIDE + (x + PAD)) << 2));
}

/**
 * Computes the 8-angle directional projection energy histogram for block (bx, by)
 * and selects the dominant edge direction using Wasm 3.0 relaxed-simd lane selection.
 */
export function estimateBlockDirection(bx: i32, by: i32): i32 {
  const x0 = bx * BLOCK_SIZE;
  const y0 = by * BLOCK_SIZE;

  // Zero partial sum & count bins (8 * 16 = 128 entries)
  for (let i: i32 = 0; i < 128; i++) {
    store<i32>(PARTIAL_PTR + <usize>(i << 2), 0);
    store<i32>(LINE_COUNT_PTR + <usize>(i << 2), 0);
  }

  // Accumulate centered luma values (x - 128) along all 8 angles
  for (let dy: i32 = 0; dy < BLOCK_SIZE; dy++) {
    for (let dx: i32 = 0; dx < BLOCK_SIZE; dx++) {
      const px = loadSrc(x0 + dx, y0 + dy) - 128;
      for (let d: i32 = 0; d < 8; d++) {
        const line = ((dy * unchecked(AY[d]) + dx * unchecked(AX[d])) >> 1) + unchecked(BIN_OFF[d]);
        const bin = (line < 0 ? 0 : line > 15 ? 15 : line) + (d << 4);
        const off = <usize>(bin << 2);
        store<i32>(PARTIAL_PTR + off, load<i32>(PARTIAL_PTR + off) + px);
        store<i32>(LINE_COUNT_PTR + off, load<i32>(LINE_COUNT_PTR + off) + 1);
      }
    }
  }

  // Compute directional line-energy cost[d] = sum_k (partial[d][k]^2 / count[d][k])
  let bestDir: i32 = 0;
  let bestCost: i32 = -1;
  let secondCost: i32 = 0;

  const blockIdx = by * BLOCKS_X + bx;
  const histBase = HIST8_PTR + <usize>((blockIdx * 8) << 2);

  for (let d: i32 = 0; d < 8; d++) {
    let cost: i32 = 0;
    const base = d << 4;
    for (let k: i32 = 0; k < 16; k++) {
      const off = <usize>((base + k) << 2);
      const cnt = load<i32>(LINE_COUNT_PTR + off);
      if (cnt > 0) {
        const s = load<i32>(PARTIAL_PTR + off);
        cost += (s * s) / cnt;
      }
    }
    store<i32>(histBase + <usize>(d << 2), cost);
    if (cost > bestCost) {
      secondCost = bestCost;
      bestCost = cost;
      bestDir = d;
    } else if (cost > secondCost) {
      secondCost = cost;
    }
  }

  // Relaxed-SIMD 4-lane comparison to compute directional anisotropy strength
  const c0 = load<i32>(histBase);
  const c1 = load<i32>(histBase + 4);
  const c2 = load<i32>(histBase + 8);
  const c3 = load<i32>(histBase + 12);
  const c4 = load<i32>(histBase + 16);
  const c5 = load<i32>(histBase + 20);
  const c6 = load<i32>(histBase + 24);
  const c7 = load<i32>(histBase + 28);

  const va = i32x4(c0, c1, c2, c3);
  const vb = i32x4(c4, c5, c6, c7);
  const vmax4 = i32x4.relaxed_laneselect(va, vb, i32x4.gt_s(va, vb));
  const laneMax = max(
    max(i32x4.extract_lane(vmax4, 0), i32x4.extract_lane(vmax4, 1)),
    max(i32x4.extract_lane(vmax4, 2), i32x4.extract_lane(vmax4, 3))
  );

  // Directional strength = best - opposite orthogonal angle cost
  const orthoDir = (bestDir + 4) & 7;
  const orthoCost = load<i32>(histBase + <usize>(orthoDir << 2));
  const strength = max(0, laneMax - orthoCost);

  store<i32>(DIR_PTR + <usize>(blockIdx << 2), bestDir);
  store<i32>(VAR_PTR + <usize>(blockIdx << 2), strength);
  return bestDir;
}
