import {
  BG_DEPTH,
  H,
  W,
  curvTagPtr,
  depthSmoothPtr,
  loadF32,
  rgbaBufPtr,
  thickSmoothPtr,
} from "./buffers";

export function shadeFluidSurface(): i32 {
  let fluidPixels: i32 = 0;

  const lx: f32 = 0.4508;
  const ly: f32 = -0.7012;
  const lz: f32 = 0.5510;
  const hx: f32 = 0.2788;
  const hy: f32 = -0.4337;
  const hz: f32 = 0.8569;
  const bgThresh: f32 = BG_DEPTH * <f32>0.5;

  for (let y: i32 = 1; y < H - 1; y++) {
    const row = y * W;
    for (let x: i32 = 1; x < W - 1; x++) {
      const idx = row + x;
      const d = loadF32(depthSmoothPtr, idx);
      if (d > bgThresh) {
        store<u32>(rgbaBufPtr + (<usize>idx << 2), 0xFF1A1410);
        store<i8>(curvTagPtr + <usize>idx, -1);
        continue;
      }

      fluidPixels++;
      const dl = loadF32(depthSmoothPtr, idx - 1);
      const dr = loadF32(depthSmoothPtr, idx + 1);
      const dt = loadF32(depthSmoothPtr, idx - W);
      const db = loadF32(depthSmoothPtr, idx + W);

      const dzdx: f32 = (dr < bgThresh && dl < bgThresh)
        ? <f32>0.5 * (dr - dl)
        : (dr < bgThresh ? (dr - d) : (dl < bgThresh ? (d - dl) : <f32>0.0));
      const dzdy: f32 = (db < bgThresh && dt < bgThresh)
        ? <f32>0.5 * (db - dt)
        : (db < bgThresh ? (db - d) : (dt < bgThresh ? (d - dt) : <f32>0.0));

      const gx: f32 = -dzdx * <f32>3.5;
      const gy: f32 = -dzdy * <f32>3.5;
      const gz: f32 = 1.0;
      const invLen: f32 = <f32>1.0 / Mathf.sqrt(gx * gx + gy * gy + gz * gz);
      const nx: f32 = gx * invLen;
      const ny: f32 = gy * invLen;
      const nz: f32 = gz * invLen;

      const lap: f32 = (dl < bgThresh ? dl : d) + (dr < bgThresh ? dr : d)
                     + (dt < bgThresh ? dt : d) + (db < bgThresh ? db : d) - <f32>4.0 * d;
      const ctag: i8 = lap > <f32>0.02 ? 1 : (lap < <f32>-0.02 ? -2 : 0);
      store<i8>(curvTagPtr + <usize>idx, ctag);

      const om: f32 = <f32>1.0 - Mathf.max(nz, <f32>0.0);
      const om2: f32 = om * om;
      const fresnel: f32 = <f32>0.02 + <f32>0.98 * (om2 * om2 * om);

      const thick = loadF32(thickSmoothPtr, idx);
      const attR: f32 = Mathf.exp(<f32>-0.55 * thick);
      const attG: f32 = Mathf.exp(<f32>-0.18 * thick);
      const attB: f32 = Mathf.exp(<f32>-0.07 * thick);

      const ndotl: f32 = Mathf.max(nx * lx + ny * ly + nz * lz, <f32>0.0);
      const ndoth: f32 = Mathf.max(nx * hx + ny * hy + nz * hz, <f32>0.0);
      const spec: f32 = Mathf.pow(ndoth, <f32>32.0) * <f32>0.85;

      const r: f32 = Mathf.min(<f32>1.0, (<f32>0.12 + <f32>0.55 * ndotl) * attR * (<f32>1.0 - fresnel) + <f32>0.7 * fresnel + spec);
      const g: f32 = Mathf.min(<f32>1.0, (<f32>0.28 + <f32>0.68 * ndotl) * attG * (<f32>1.0 - fresnel) + <f32>0.8 * fresnel + spec);
      const b: f32 = Mathf.min(<f32>1.0, (<f32>0.45 + <f32>0.75 * ndotl) * attB * (<f32>1.0 - fresnel) + <f32>0.95 * fresnel + spec);

      const rb: u32 = <u32>(r * <f32>255.0);
      const gb: u32 = <u32>(g * <f32>255.0);
      const bb: u32 = <u32>(b * <f32>255.0);
      const rgba: u32 = 0xFF000000 | (bb << 16) | (gb << 8) | rb;
      store<u32>(rgbaBufPtr + (<usize>idx << 2), rgba);
    }
  }

  return fluidPixels;
}
