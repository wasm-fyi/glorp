import {
  BLOCK_SIZE,
  BLOCKS_X,
  CLEAN_PTR,
  DIR_PTR,
  DST_PTR,
  FRAME_W,
  PAD,
  SRC_PTR,
  STRIDE,
  VAR_PTR,
} from "./arena";

// Primary tap offsets (dx, dy) for distances k=1, 2 along the 8 angles
const PRI_DX1: StaticArray<i32> = [1, 1, 1, 1, 0, -1, -1, -1];
const PRI_DY1: StaticArray<i32> = [0, 0, -1, -1, -1, -1, -1, 0];
const PRI_DX2: StaticArray<i32> = [2, 2, 2, 1, 0, -1, -2, -2];
const PRI_DY2: StaticArray<i32> = [0, -1, -2, -2, -2, -2, -2, -1];

@inline
function constrainDiff(diff: i32, thresh: i32, damping: i32): i32 {
  if (thresh <= 0) return 0;
  const ad = diff < 0 ? -diff : diff;
  if (ad >= thresh) return 0;
  const shift = max(0, damping - (thresh > 16 ? 2 : 1));
  const pv = max(0, thresh - (ad >> shift));
  const mag = ad < pv ? ad : pv;
  return diff < 0 ? -mag : mag;
}

@inline
function loadPadded(x: i32, y: i32): i32 {
  return load<i32>(SRC_PTR + <usize>(((y + PAD) * STRIDE + (x + PAD)) << 2));
}

/**
 * Applies CDEF-style directional adaptive deringing to block (bx, by) using
 * primary taps along `dir` and perpendicular secondary taps with conditional clamping.
 */
export function deringBlock(
  bx: i32,
  by: i32,
  priStrength: i32,
  secStrength: i32,
  damping: i32
): void {
  const blockIdx = by * BLOCKS_X + bx;
  const dir = load<i32>(DIR_PTR + <usize>(blockIdx << 2));
  const strength = load<i32>(VAR_PTR + <usize>(blockIdx << 2));

  // Scale primary threshold by directional confidence (high anisotropy -> stronger directional smoothing)
  const adaptivePri = strength > 800 ? priStrength : max(4, (priStrength * 3) >> 2);

  const px1 = unchecked(PRI_DX1[dir]);
  const py1 = unchecked(PRI_DY1[dir]);
  const px2 = unchecked(PRI_DX2[dir]);
  const py2 = unchecked(PRI_DY2[dir]);

  const secDirA = (dir + 2) & 7;
  const secDirB = (dir + 6) & 7;
  const sx1 = unchecked(PRI_DX1[secDirA]);
  const sy1 = unchecked(PRI_DY1[secDirA]);
  const sx2 = unchecked(PRI_DX1[secDirB]);
  const sy2 = unchecked(PRI_DY1[secDirB]);

  const x0 = bx * BLOCK_SIZE;
  const y0 = by * BLOCK_SIZE;

  const vZero = i32x4.splat(0);
  const vMax = i32x4.splat(255);

  for (let dy: i32 = 0; dy < BLOCK_SIZE; dy++) {
    const y = y0 + dy;
    let outVec0: i32 = 0;
    let outVec1: i32 = 0;
    let outVec2: i32 = 0;
    let outVec3: i32 = 0;

    for (let dx: i32 = 0; dx < BLOCK_SIZE; dx++) {
      const x = x0 + dx;
      const c = loadPadded(x, y);

      let sum: i32 = 0;
      sum += 4 * constrainDiff(loadPadded(x + px1, y + py1) - c, adaptivePri, damping);
      sum += 4 * constrainDiff(loadPadded(x - px1, y - py1) - c, adaptivePri, damping);
      sum += 2 * constrainDiff(loadPadded(x + px2, y + py2) - c, adaptivePri, damping);
      sum += 2 * constrainDiff(loadPadded(x - px2, y - py2) - c, adaptivePri, damping);

      sum += 2 * constrainDiff(loadPadded(x + sx1, y + sy1) - c, secStrength, damping);
      sum += 2 * constrainDiff(loadPadded(x - sx1, y - sy1) - c, secStrength, damping);
      sum += 1 * constrainDiff(loadPadded(x + sx2, y + sy2) - c, secStrength, damping);
      sum += 1 * constrainDiff(loadPadded(x - sx2, y - sy2) - c, secStrength, damping);

      // Total max tap weight = 18; normalize with (8 + sum - (sum < 0 ? 1 : 0)) >> 4
      const roundBias = sum < 0 ? 7 : 8;
      const outPx = c + ((sum + roundBias) >> 4);

      const lane = dx & 3;
      if (lane == 0) outVec0 = outPx;
      else if (lane == 1) outVec1 = outPx;
      else if (lane == 2) outVec2 = outPx;
      else outVec3 = outPx;

      if (lane == 3) {
        // Clamp 4 pixels simultaneously via Wasm 3.0 i32x4.relaxed_laneselect
        let v = i32x4(outVec0, outVec1, outVec2, outVec3);
        v = i32x4.relaxed_laneselect(vZero, v, i32x4.lt_s(v, vZero));
        v = i32x4.relaxed_laneselect(vMax, v, i32x4.gt_s(v, vMax));
        const baseDst = DST_PTR + <usize>((y * FRAME_W + (x - 3)) << 2);
        v128.store(baseDst, v);
      }
    }
  }
}

/**
 * Computes frame MSE against reference clean image using Wasm 3.0 f32x4.relaxed_madd.
 */
export function computeFrameMseRelaxed(totalPixels: i32): f32 {
  let acc = f32x4.splat(0.0);
  for (let i: i32 = 0; i + 4 <= totalPixels; i += 4) {
    const off = <usize>(i << 2);
    const vc = f32x4.convert_i32x4_s(v128.load(CLEAN_PTR + off));
    const vd = f32x4.convert_i32x4_s(v128.load(DST_PTR + off));
    const diff = f32x4.sub(vc, vd);
    acc = f32x4.relaxed_madd(diff, diff, acc);
  }
  const sum =
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3);
  return sum / <f32>totalPixels;
}
