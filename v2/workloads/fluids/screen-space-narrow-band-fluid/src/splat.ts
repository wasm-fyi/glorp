import {
  BG_DEPTH,
  H,
  NPARTICLES,
  W,
  clearFluidBuffers,
  loadF32,
  particlePtr,
  storeF32,
} from "./buffers";

// Generates a deterministic 3D splashing fluid wave + pouring stream in screen space
export function generateFluidParticles(phase: f32): void {
  for (let i: i32 = 0; i < NPARTICLES; i++) {
    const t: f32 = <f32>i / <f32>NPARTICLES;
    let x: f32;
    let y: f32;
    let z: f32;
    let r: f32;

    if (i < 340) {
      const row = i / 20;
      const col = i % 20;
      const u: f32 = <f32>col / <f32>19.0;
      const v: f32 = <f32>row / <f32>16.0;
      x = <f32>14.0 + u * <f32>68.0 + Mathf.sin(v * <f32>6.283 + phase) * <f32>2.4;
      const wave: f32 = <f32>4.5 * Mathf.sin(u * <f32>9.42 + phase) + <f32>2.2 * Mathf.cos(v * <f32>6.28);
      y = <f32>52.0 + v * <f32>30.0 + wave;
      z = <f32>4.2 + v * <f32>3.0 + <f32>0.8 * Mathf.cos(u * <f32>6.28 + phase);
      r = <f32>3.2 + <f32>0.5 * Mathf.sin(t * <f32>25.0);
    } else {
      const k = i - 340;
      const frac: f32 = <f32>k / <f32>172.0;
      const ang: f32 = <f32>k * <f32>2.39996;
      const rad: f32 = <f32>1.5 + <f32>4.5 * frac;
      x = <f32>48.0 + Mathf.cos(ang + phase) * rad;
      y = <f32>14.0 + frac * <f32>40.0 + <f32>1.5 * Mathf.sin(frac * <f32>12.0 + phase);
      z = <f32>5.4 + Mathf.sin(ang + phase) * (rad * <f32>0.45);
      r = <f32>2.6 + <f32>0.6 * (<f32>1.0 - frac);
    }

    const base = particlePtr + (<usize>i << 4);
    store<f32>(base, x);
    store<f32>(base + 4, y);
    store<f32>(base + 8, z);
    store<f32>(base + 12, r);
  }
}

// Splat spherical particle depths (min-depth z-test) and soft Beer-Lambert thickness
export function splatFluidParticles(depthPtr: usize, thickPtr: usize): void {
  clearFluidBuffers();

  for (let i: i32 = 0; i < NPARTICLES; i++) {
    const base = particlePtr + (<usize>i << 4);
    const px = load<f32>(base);
    const py = load<f32>(base + 4);
    const pz = load<f32>(base + 8);
    const pr = load<f32>(base + 12);

    const ir = <i32>Mathf.ceil(pr);
    let x0 = <i32>Mathf.floor(px) - ir;
    let x1 = <i32>Mathf.ceil(px) + ir;
    let y0 = <i32>Mathf.floor(py) - ir;
    let y1 = <i32>Mathf.ceil(py) + ir;

    if (x0 < 0) x0 = 0;
    if (x1 >= W) x1 = W - 1;
    if (y0 < 0) y0 = 0;
    if (y1 >= H) y1 = H - 1;

    const r2: f32 = pr * pr;
    const invR2: f32 = <f32>1.0 / r2;

    for (let y = y0; y <= y1; y++) {
      const dy: f32 = <f32>y + <f32>0.5 - py;
      const dy2: f32 = dy * dy;
      const row = y * W;
      for (let x = x0; x <= x1; x++) {
        const dx: f32 = <f32>x + <f32>0.5 - px;
        const d2: f32 = dx * dx + dy2;
        if (d2 >= r2) continue;

        const norm2: f32 = d2 * invR2;
        const nz: f32 = Mathf.sqrt(<f32>1.0 - norm2);
        const fragDepth: f32 = pz - nz * (pr * <f32>0.12);
        const idx = row + x;

        const prevD = loadF32(depthPtr, idx);
        if (fragDepth < prevD) {
          storeF32(depthPtr, idx, fragDepth);
        }
        const prevT = loadF32(thickPtr, idx);
        storeF32(thickPtr, idx, prevT + <f32>0.35 * nz);
      }
    }
  }

  for (let i: i32 = 0; i < W * H; i++) {
    if (loadF32(thickPtr, i) <= <f32>0.0) {
      storeF32(depthPtr, i, BG_DEPTH);
    }
  }
}
