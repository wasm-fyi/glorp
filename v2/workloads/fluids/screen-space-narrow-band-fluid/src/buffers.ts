export const W: i32 = 96;
export const H: i32 = 96;
export const NPIX: i32 = W * H;
export const NPIX_BYTES: usize = <usize>(NPIX * 4);
export const NPARTICLES: i32 = 512;

export const BG_DEPTH: f32 = 1000.0;

// Static memory buffers (zero GC / zero leaks across invocations)
export const depthBufPtr: usize = memory.data(NPIX * 4);
export const depthTmpPtr: usize = memory.data(NPIX * 4);
export const depthSmoothPtr: usize = memory.data(NPIX * 4);
export const thickBufPtr: usize = memory.data(NPIX * 4);
export const thickTmpPtr: usize = memory.data(NPIX * 4);
export const thickSmoothPtr: usize = memory.data(NPIX * 4);
export const rgbaBufPtr: usize = memory.data(NPIX * 4);
export const curvTagPtr: usize = memory.data(NPIX);

// Particle buffer: [x, y, z, radius] * NPARTICLES (16 bytes per particle)
export const particlePtr: usize = memory.data(NPARTICLES * 16);

@inline
export function loadF32(base: usize, idx: i32): f32 {
  return load<f32>(base + (<usize>idx << 2));
}

@inline
export function storeF32(base: usize, idx: i32, val: f32): void {
  store<f32>(base + (<usize>idx << 2), val);
}

export function clearFluidBuffers(): void {
  const bg = f32x4.splat(BG_DEPTH);
  const zero = f32x4.splat(0.0);
  for (let i: i32 = 0; i < NPIX; i += 4) {
    const off: usize = <usize>i << 2;
    v128.store(depthBufPtr + off, bg);
    v128.store(depthTmpPtr + off, bg);
    v128.store(depthSmoothPtr + off, bg);
    v128.store(thickBufPtr + off, zero);
    v128.store(thickTmpPtr + off, zero);
    v128.store(thickSmoothPtr + off, zero);
  }
  memory.fill(rgbaBufPtr, 0, NPIX_BYTES);
  memory.fill(curvTagPtr, 0, <usize>NPIX);
}
