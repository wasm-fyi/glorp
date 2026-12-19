import {
  BASE_H,
  BASE_W,
  MAX_KEYPOINTS,
  cornerScore_ptr,
  gradAx_ptr,
  gradAy_ptr,
  kpScore_ptr,
  kpU_ptr,
  kpV_ptr,
  kpValid_ptr,
  kpX_ptr,
  kpY_ptr,
  loadF32,
  storeF32,
  storeI32,
} from "./memory_layout";

/// Detect top Shi-Tomasi corners (min eigenvalue of 2x2 structure tensor over 5x5 window) with 7x7 NMS.
export function detectShiTomasiCorners(): i32 {
  const margin: i32 = 10;
  const winR: i32 = 2;

  for (let i: i32 = 0; i < BASE_W * BASE_H; i++) {
    storeF32(cornerScore_ptr, i, 0.0);
  }

  for (let y: i32 = margin; y < BASE_H - margin; y++) {
    for (let x: i32 = margin; x < BASE_W - margin; x++) {
      let gxx: f32 = 0.0;
      let gxy: f32 = 0.0;
      let gyy: f32 = 0.0;

      for (let wy: i32 = -winR; wy <= winR; wy++) {
        const row = (y + wy) * BASE_W;
        for (let wx: i32 = -winR; wx <= winR; wx++) {
          const idx = row + x + wx;
          const ix = loadF32(gradAx_ptr, idx);
          const iy = loadF32(gradAy_ptr, idx);
          gxx += ix * ix;
          gxy += ix * iy;
          gyy += iy * iy;
        }
      }

      // Minimum eigenvalue of symmetric 2x2 matrix [gxx, gxy; gxy, gyy]
      const trace = gxx + gyy;
      const diff = gxx - gyy;
      const disc = Mathf.sqrt(diff * diff + 4.0 * gxy * gxy);
      const lambdaMin: f32 = 0.5 * (trace - disc);
      storeF32(cornerScore_ptr, y * BASE_W + x, lambdaMin);
    }
  }

  // 7x7 Non-Maximum Suppression + top-K insertion into keypoint table
  let count: i32 = 0;
  for (let i: i32 = 0; i < MAX_KEYPOINTS; i++) {
    storeF32(kpScore_ptr, i, -1.0);
    storeI32(kpValid_ptr, i, 0);
  }

  for (let y: i32 = margin; y < BASE_H - margin; y++) {
    for (let x: i32 = margin; x < BASE_W - margin; x++) {
      const s = loadF32(cornerScore_ptr, y * BASE_W + x);
      if (s < 50.0) continue;

      let isMax = true;
      for (let ny: i32 = -3; ny <= 3 && isMax; ny++) {
        const nRow = (y + ny) * BASE_W;
        for (let nx: i32 = -3; nx <= 3; nx++) {
          if (nx == 0 && ny == 0) continue;
          if (loadF32(cornerScore_ptr, nRow + x + nx) > s) {
            isMax = false;
            break;
          }
        }
      }
      if (!isMax) continue;

      // Insert into sorted top MAX_KEYPOINTS list
      if (count < MAX_KEYPOINTS || s > loadF32(kpScore_ptr, MAX_KEYPOINTS - 1)) {
        let pos = count < MAX_KEYPOINTS ? count : MAX_KEYPOINTS - 1;
        while (pos > 0 && loadF32(kpScore_ptr, pos - 1) < s) {
          storeF32(kpScore_ptr, pos, loadF32(kpScore_ptr, pos - 1));
          storeF32(kpX_ptr, pos, loadF32(kpX_ptr, pos - 1));
          storeF32(kpY_ptr, pos, loadF32(kpY_ptr, pos - 1));
          pos--;
        }
        storeF32(kpScore_ptr, pos, s);
        storeF32(kpX_ptr, pos, <f32>x);
        storeF32(kpY_ptr, pos, <f32>y);
        storeF32(kpU_ptr, pos, 0.0);
        storeF32(kpV_ptr, pos, 0.0);
        storeI32(kpValid_ptr, pos, 1);
        if (count < MAX_KEYPOINTS) count++;
      }
    }
  }

  return count;
}
