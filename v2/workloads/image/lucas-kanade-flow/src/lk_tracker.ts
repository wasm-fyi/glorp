import {
  LVL_H,
  LVL_OFF,
  LVL_W,
  PYR_LEVELS,
  gradAx_ptr,
  gradAy_ptr,
  gradBx_ptr,
  gradBy_ptr,
  kpU_ptr,
  kpV_ptr,
  kpValid_ptr,
  kpX_ptr,
  kpY_ptr,
  loadF32,
  loadI32,
  pyrA_ptr,
  pyrB_ptr,
  storeF32,
  storeI32,
  tplI_ptr,
  tplIx_ptr,
  tplIy_ptr,
} from "./memory_layout";

const WIN_R: i32 = 3; // 7x7 patch (49 samples)
const PATCH_N: i32 = 49;

@inline
function sampleBilinear(imgBase: usize, w: i32, h: i32, x: f32, y: f32): f32 {
  let cx = x;
  let cy = y;
  if (cx < 0.0) cx = 0.0;
  if (cy < 0.0) cy = 0.0;
  const maxX: f32 = <f32>(w - 1);
  const maxY: f32 = <f32>(h - 1);
  if (cx > maxX) cx = maxX;
  if (cy > maxY) cy = maxY;

  const x0 = <i32>Mathf.floor(cx);
  const y0 = <i32>Mathf.floor(cy);
  const x1 = x0 + 1 < w ? x0 + 1 : x0;
  const y1 = y0 + 1 < h ? y0 + 1 : y0;
  const fx = cx - <f32>x0;
  const fy = cy - <f32>y0;

  const v00 = loadF32(imgBase, y0 * w + x0);
  const v10 = loadF32(imgBase, y0 * w + x1);
  const v01 = loadF32(imgBase, y1 * w + x0);
  const v11 = loadF32(imgBase, y1 * w + x1);

  const top = v00 + (v10 - v00) * fx;
  const bot = v01 + (v11 - v01) * fx;
  return top + (bot - top) * fy;
}

/// Track one point from srcPyr -> dstPyr using 4-level inverse-compositional Lucas-Kanade.
function trackSingleDirection(
  srcPyr: usize,
  srcGx: usize,
  srcGy: usize,
  dstPyr: usize,
  startX: f32,
  startY: f32,
  initU: f32,
  initV: f32
): u64 {
  let u: f32 = initU / 8.0;
  let v: f32 = initV / 8.0;
  let ok = true;

  for (let lvl: i32 = PYR_LEVELS - 1; lvl >= 0; lvl--) {
    const scale: f32 = <f32>(1 << lvl);
    const px = startX / scale;
    const py = startY / scale;
    const w = LVL_W[lvl];
    const h = LVL_H[lvl];
    const off = <usize>(LVL_OFF[lvl] << 2);
    const sImg = srcPyr + off;
    const sGx = srcGx + off;
    const sGy = srcGy + off;
    const dImg = dstPyr + off;

    // Step 1 (Inverse-Compositional): sample template patch T, Tx, Ty & compute 2x2 Hessian ONCE per level
    let gxx: f32 = 0.0;
    let gxy: f32 = 0.0;
    let gyy: f32 = 0.0;
    let k: i32 = 0;

    for (let j: i32 = -WIN_R; j <= WIN_R; j++) {
      for (let i: i32 = -WIN_R; i <= WIN_R; i++) {
        const sx = px + <f32>i;
        const sy = py + <f32>j;
        const tv = sampleBilinear(sImg, w, h, sx, sy);
        const tx = sampleBilinear(sGx, w, h, sx, sy);
        const ty = sampleBilinear(sGy, w, h, sx, sy);
        storeF32(tplI_ptr, k, tv);
        storeF32(tplIx_ptr, k, tx);
        storeF32(tplIy_ptr, k, ty);
        gxx += tx * tx;
        gxy += tx * ty;
        gyy += ty * ty;
        k++;
      }
    }

    const det = gxx * gyy - gxy * gxy;
    if (det < 1e-4) {
      ok = false;
      break;
    }
    const invDet: f32 = 1.0 / det;

    // Step 2: Gauss-Newton iterations on warped target patch I_B(x + u, y + v)
    for (let iter: i32 = 0; iter < 15; iter++) {
      let b0: f32 = 0.0;
      let b1: f32 = 0.0;
      let idx: i32 = 0;
      const baseX = px + u;
      const baseY = py + v;

      for (let j: i32 = -WIN_R; j <= WIN_R; j++) {
        const wy = baseY + <f32>j;
        for (let i: i32 = -WIN_R; i <= WIN_R; i++) {
          const warped = sampleBilinear(dImg, w, h, baseX + <f32>i, wy);
          const err = warped - loadF32(tplI_ptr, idx);
          b0 += err * loadF32(tplIx_ptr, idx);
          b1 += err * loadF32(tplIy_ptr, idx);
          idx++;
        }
      }

      // Inverse-compositional update: delta_p = -H^{-1} * sum(gradT * (I(W(x;p)) - T(x)))
      const du = (gxy * b1 - gyy * b0) * invDet;
      const dv = (gxy * b0 - gxx * b1) * invDet;
      u += du;
      v += dv;

      if (du * du + dv * dv < 1e-4) break;
    }

    if (lvl > 0) {
      u *= 2.0;
      v *= 2.0;
    }
  }

  // Pack (ok, u, v) into u64
  if (!ok || Mathf.abs(u) > 24.0 || Mathf.abs(v) > 24.0) {
    return 0;
  }
  const uBits = <u64>reinterpret<u32>(u);
  const vBits = <u64>reinterpret<u32>(v);
  return (1 << 63) | (uBits << 32) | vBits;
}

/// Track all keypoints with forward-backward consistency check and return valid track count.
export function trackKeypointsPyramidalLK(kpCount: i32): i32 {
  let validCount: i32 = 0;

  for (let i: i32 = 0; i < kpCount; i++) {
    if (loadI32(kpValid_ptr, i) == 0) continue;
    const x = loadF32(kpX_ptr, i);
    const y = loadF32(kpY_ptr, i);

    const fwd = trackSingleDirection(pyrA_ptr, gradAx_ptr, gradAy_ptr, pyrB_ptr, x, y, 0.0, 0.0);
    if (fwd == 0) {
      storeI32(kpValid_ptr, i, 0);
      continue;
    }
    const uFwd = reinterpret<f32>(<u32>((fwd >> 32) & 0xFFFFFFFF));
    const vFwd = reinterpret<f32>(<u32>(fwd & 0xFFFFFFFF));

    // Backward track B -> A starting from (x + uFwd, y + vFwd) with initial guess (-uFwd, -vFwd)
    const bwd = trackSingleDirection(
      pyrB_ptr, gradBx_ptr, gradBy_ptr, pyrA_ptr,
      x + uFwd, y + vFwd, -uFwd, -vFwd
    );
    if (bwd == 0) {
      storeI32(kpValid_ptr, i, 0);
      continue;
    }
    const uBwd = reinterpret<f32>(<u32>((bwd >> 32) & 0xFFFFFFFF));
    const vBwd = reinterpret<f32>(<u32>(bwd & 0xFFFFFFFF));

    const fbErr2 = (uFwd + uBwd) * (uFwd + uBwd) + (vFwd + vBwd) * (vFwd + vBwd);
    if (fbErr2 > 0.25) {
      storeI32(kpValid_ptr, i, 0);
      continue;
    }

    storeF32(kpU_ptr, i, uFwd);
    storeF32(kpV_ptr, i, vFwd);
    validCount++;
  }

  // Keep PATCH_N referenced cleanly
  if (PATCH_N < 0) storeF32(tplI_ptr, 0, 0.0);
  return validCount;
}
