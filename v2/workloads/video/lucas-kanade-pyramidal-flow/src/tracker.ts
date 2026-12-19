import {
  LEVELS,
  W0,
  H0,
  levelWidth,
  levelHeight,
  levelOffsetFloats,
  sampleBilinear,
} from "./pyramid";

export const MAX_KEYPOINTS: i32 = 160;
const WIN_R: i32 = 3; // 7x7 window = 49 pixels, padded to 52 floats for 13x SIMD4
const PATCH_PAD: i32 = 52;
const LK_ITERS: i32 = 6;

// Static patch buffers for SIMD128 Hessian and temporal gradient dot products
const patchI = memory.data(PATCH_PAD * 4);
const patchIx = memory.data(PATCH_PAD * 4);
const patchIy = memory.data(PATCH_PAD * 4);
const patchDiff = memory.data(PATCH_PAD * 4);

// Corner score map for level 0 (128 * 96 floats)
const cornerScoreMap = memory.data(W0 * H0 * 4);

@inline
function hadd4(v: v128): f32 {
  return (
    f32x4.extract_lane(v, 0) +
    f32x4.extract_lane(v, 1) +
    f32x4.extract_lane(v, 2) +
    f32x4.extract_lane(v, 3)
  );
}

/**
 * Shi-Tomasi minimum-eigenvalue corner detector on level 0 with 5x5 NMS.
 * Writes selected keypoints into kpX, kpY (f32 arrays) and returns count.
 */
export function detectShiTomasiCorners(
  ixPtr: usize,
  iyPtr: usize,
  kpXPtr: usize,
  kpYPtr: usize,
  kpScorePtr: usize
): i32 {
  memory.fill(cornerScoreMap, 0, <usize>(W0 * H0 * 4));

  // Compute min eigenvalue of 3x3 structure tensor at each interior pixel
  for (let y: i32 = 4; y < H0 - 4; y++) {
    for (let x: i32 = 4; x < W0 - 4; x++) {
      let gxx: f32 = 0.0;
      let gyy: f32 = 0.0;
      let gxy: f32 = 0.0;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        const rowOff = (y + dy) * W0 + x;
        for (let dx: i32 = -1; dx <= 1; dx++) {
          const idx = <usize>(rowOff + dx) << 2;
          const vx = load<f32>(ixPtr + idx);
          const vy = load<f32>(iyPtr + idx);
          gxx += vx * vx;
          gyy += vy * vy;
          gxy += vx * vy;
        }
      }
      const trace: f32 = gxx + gyy;
      const diff: f32 = gxx - gyy;
      const disc: f32 = Mathf.sqrt(diff * diff + <f32>4.0 * gxy * gxy);
      const lambdaMin: f32 = <f32>0.5 * (trace - disc);
      if (lambdaMin > 25.0) {
        store<f32>(cornerScoreMap + (<usize>(y * W0 + x) << 2), lambdaMin);
      }
    }
  }

  // Non-maximum suppression (5x5) and insertion into top-MAX_KEYPOINTS list
  let count: i32 = 0;
  for (let y: i32 = 5; y < H0 - 5; y++) {
    for (let x: i32 = 5; x < W0 - 5; x++) {
      const s = load<f32>(cornerScoreMap + (<usize>(y * W0 + x) << 2));
      if (s <= 0.0) continue;

      let isMax = true;
      for (let dy: i32 = -2; dy <= 2 && isMax; dy++) {
        for (let dx: i32 = -2; dx <= 2; dx++) {
          if (dx == 0 && dy == 0) continue;
          const ns = load<f32>(cornerScoreMap + (<usize>((y + dy) * W0 + (x + dx)) << 2));
          if (ns > s || (ns == s && (dy < 0 || (dy == 0 && dx < 0)))) {
            isMax = false;
            break;
          }
        }
      }
      if (!isMax) continue;

      // Insert sorted descending into fixed buffer
      if (count < MAX_KEYPOINTS) {
        let pos = count;
        while (pos > 0 && load<f32>(kpScorePtr + (<usize>(pos - 1) << 2)) < s) {
          store<f32>(kpScorePtr + (<usize>pos << 2), load<f32>(kpScorePtr + (<usize>(pos - 1) << 2)));
          store<f32>(kpXPtr + (<usize>pos << 2), load<f32>(kpXPtr + (<usize>(pos - 1) << 2)));
          store<f32>(kpYPtr + (<usize>pos << 2), load<f32>(kpYPtr + (<usize>(pos - 1) << 2)));
          pos--;
        }
        store<f32>(kpScorePtr + (<usize>pos << 2), s);
        store<f32>(kpXPtr + (<usize>pos << 2), <f32>x);
        store<f32>(kpYPtr + (<usize>pos << 2), <f32>y);
        count++;
      } else {
        const tail = load<f32>(kpScorePtr + (<usize>(MAX_KEYPOINTS - 1) << 2));
        if (s > tail) {
          let pos = MAX_KEYPOINTS - 1;
          while (pos > 0 && load<f32>(kpScorePtr + (<usize>(pos - 1) << 2)) < s) {
            store<f32>(kpScorePtr + (<usize>pos << 2), load<f32>(kpScorePtr + (<usize>(pos - 1) << 2)));
            store<f32>(kpXPtr + (<usize>pos << 2), load<f32>(kpXPtr + (<usize>(pos - 1) << 2)));
            store<f32>(kpYPtr + (<usize>pos << 2), load<f32>(kpYPtr + (<usize>(pos - 1) << 2)));
            pos--;
          }
          store<f32>(kpScorePtr + (<usize>pos << 2), s);
          store<f32>(kpXPtr + (<usize>pos << 2), <f32>x);
          store<f32>(kpYPtr + (<usize>pos << 2), <f32>y);
        }
      }
    }
  }
  return count;
}

/**
 * Coarse-to-fine 4-level pyramidal iterative Lucas-Kanade tracker.
 * Uses SIMD128 f32x4 for 2x2 spatial Hessian accumulation and mismatch dot-products.
 */
export function trackPyramidalLK(
  prevPyrPtr: usize,
  nextPyrPtr: usize,
  ixPtr: usize,
  iyPtr: usize,
  kpXPtr: usize,
  kpYPtr: usize,
  outXPtr: usize,
  outYPtr: usize,
  outErrPtr: usize,
  outStatusPtr: usize,
  kpCount: i32
): i32 {
  // Zero padding lanes 49..51 once
  memory.fill(patchI + 49 * 4, 0, 12);
  memory.fill(patchIx + 49 * 4, 0, 12);
  memory.fill(patchIy + 49 * 4, 0, 12);
  memory.fill(patchDiff + 49 * 4, 0, 12);

  let trackedCount: i32 = 0;

  for (let k: i32 = 0; k < kpCount; k++) {
    const x0 = load<f32>(kpXPtr + (<usize>k << 2));
    const y0 = load<f32>(kpYPtr + (<usize>k << 2));

    let gx: f32 = 0.0;
    let gy: f32 = 0.0;
    let valid: u8 = 1;
    let finalErr: f32 = 0.0;

    for (let lvl: i32 = LEVELS - 1; lvl >= 0; lvl--) {
      const w = levelWidth(lvl);
      const h = levelHeight(lvl);
      const offBytes = <usize>levelOffsetFloats(lvl) << 2;
      const imgI = prevPyrPtr + offBytes;
      const imgJ = nextPyrPtr + offBytes;
      const gIx = ixPtr + offBytes;
      const gIy = iyPtr + offBytes;

      const scale: f32 = 1.0 / <f32>(1 << lvl);
      const px = x0 * scale;
      const py = y0 * scale;

      if (px < 1.0 || py < 1.0 || px > <f32>(w - 2) || py > <f32>(h - 2)) {
        valid = 0;
        break;
      }

      // Extract 7x7 template patch I, Ix, Iy around (px, py)
      let pIdx: i32 = 0;
      for (let wy: i32 = -WIN_R; wy <= WIN_R; wy++) {
        for (let wx: i32 = -WIN_R; wx <= WIN_R; wx++) {
          const sx = px + <f32>wx;
          const sy = py + <f32>wy;
          const pByte = <usize>pIdx << 2;
          store<f32>(patchI + pByte, sampleBilinear(imgI, w, h, sx, sy));
          store<f32>(patchIx + pByte, sampleBilinear(gIx, w, h, sx, sy));
          store<f32>(patchIy + pByte, sampleBilinear(gIy, w, h, sx, sy));
          pIdx++;
        }
      }

      // Compute 2x2 spatial Hessian G using SIMD128 (13 x 4 floats)
      let accXX = f32x4.splat(0.0);
      let accYY = f32x4.splat(0.0);
      let accXY = f32x4.splat(0.0);
      for (let i: i32 = 0; i < PATCH_PAD; i += 4) {
        const bo = <usize>i << 2;
        const vx = v128.load(patchIx + bo);
        const vy = v128.load(patchIy + bo);
        accXX = f32x4.add(accXX, f32x4.mul(vx, vx));
        accYY = f32x4.add(accYY, f32x4.mul(vy, vy));
        accXY = f32x4.add(accXY, f32x4.mul(vx, vy));
      }
      const gxx = hadd4(accXX);
      const gyy = hadd4(accYY);
      const gxy = hadd4(accXY);
      const det: f32 = gxx * gyy - gxy * gxy;

      if (det < 1e-3) {
        if (lvl == 0) valid = 0;
        if (lvl > 0) {
          gx *= 2.0;
          gy *= 2.0;
        }
        continue;
      }
      const invDet: f32 = <f32>1.0 / det;

      // Iterative Lucas-Kanade Newton-Raphson refinement
      let vx: f32 = 0.0;
      let vy: f32 = 0.0;
      for (let iter: i32 = 0; iter < LK_ITERS; iter++) {
        const cx = px + gx + vx;
        const cy = py + gy + vy;
        if (cx < -2.0 || cy < -2.0 || cx > <f32>(w + 1) || cy > <f32>(h + 1)) {
          valid = 0;
          break;
        }

        let jIdx: i32 = 0;
        for (let wy: i32 = -WIN_R; wy <= WIN_R; wy++) {
          for (let wx: i32 = -WIN_R; wx <= WIN_R; wx++) {
            const jVal = sampleBilinear(imgJ, w, h, cx + <f32>wx, cy + <f32>wy);
            const pByte = <usize>jIdx << 2;
            store<f32>(patchDiff + pByte, load<f32>(patchI + pByte) - jVal);
            jIdx++;
          }
        }

        let accBx = f32x4.splat(0.0);
        let accBy = f32x4.splat(0.0);
        let accErr = f32x4.splat(0.0);
        for (let i: i32 = 0; i < PATCH_PAD; i += 4) {
          const bo = <usize>i << 2;
          const vd = v128.load(patchDiff + bo);
          const vix = v128.load(patchIx + bo);
          const viy = v128.load(patchIy + bo);
          accBx = f32x4.add(accBx, f32x4.mul(vd, vix));
          accBy = f32x4.add(accBy, f32x4.mul(vd, viy));
          accErr = f32x4.add(accErr, f32x4.mul(vd, vd));
        }

        const bx: f32 = hadd4(accBx);
        const by: f32 = hadd4(accBy);
        finalErr = hadd4(accErr) / <f32>49.0;

        // Solve G * eta = b
        const dx: f32 = (gyy * bx - gxy * by) * invDet;
        const dy: f32 = (gxx * by - gxy * bx) * invDet;
        vx += dx;
        vy += dy;

        if (dx * dx + dy * dy < 1e-4) {
          break;
        }
      }

      if (valid == 0) break;

      if (lvl > 0) {
        gx = 2.0 * (gx + vx);
        gy = 2.0 * (gy + vy);
      } else {
        gx += vx;
        gy += vy;
      }
    }

    const outByte = <usize>k << 2;
    if (valid != 0 && finalErr < 900.0) {
      store<f32>(outXPtr + outByte, x0 + gx);
      store<f32>(outYPtr + outByte, y0 + gy);
      store<f32>(outErrPtr + outByte, finalErr);
      store<u8>(outStatusPtr + <usize>k, 1);
      trackedCount++;
    } else {
      store<f32>(outXPtr + outByte, x0);
      store<f32>(outYPtr + outByte, y0);
      store<f32>(outErrPtr + outByte, 9999.0);
      store<u8>(outStatusPtr + <usize>k, 0);
    }
  }

  return trackedCount;
}
