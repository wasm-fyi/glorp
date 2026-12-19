// Deterministic noisy geometric test image (128x128x3 f32 RGB planes)

export const IMG_W: i32 = 128;
export const IMG_H: i32 = 128;
export const PLANE_PIXELS: i32 = IMG_W * IMG_H; // 16384

export function synthesizeNoisyImage(
  rPlane: StaticArray<f32>,
  gPlane: StaticArray<f32>,
  bPlane: StaticArray<f32>,
  seed: u32
): void {
  let rng: u32 = seed;
  for (let y: i32 = 0; y < IMG_H; y++) {
    for (let x: i32 = 0; x < IMG_W; x++) {
      const idx = y * IMG_W + x;
      let r: f32 = 28.0 + <f32>x * 0.25;
      let g: f32 = 34.0 + <f32>y * 0.20;
      let b: f32 = 44.0;

      // Crisp rotated square (high-contrast edges)
      const dx = x - 64;
      const dy = y - 64;
      const rotX = dx + dy;
      const rotY = dx - dy;
      if (rotX > -38 && rotX < 38 && rotY > -38 && rotY < 38) {
        r = 215.0;
        g = 175.0;
        b = 55.0;
      }

      // Concentric circle ring inside square
      const dist2 = dx * dx + dy * dy;
      if (dist2 < 484 && dist2 > 144) {
        r = 45.0;
        g = 210.0;
        b = 225.0;
      }

      // Sharp horizontal/vertical calibration bars
      if (y >= 10 && y < 22 && x >= 12 && x < 116) {
        const stripe = ((x - 12) / 8) & 1;
        if (stripe == 0) {
          r = 235.0;
          g = 235.0;
          b = 235.0;
        } else {
          r = 20.0;
          g = 20.0;
          b = 25.0;
        }
      }

      // Deterministic triangular-distributed noise (pseudo-Gaussian)
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const n1: i32 = <i32>(rng & 0xFF) - 128;
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const n2: i32 = <i32>(rng & 0xFF) - 128;
      const noise: f32 = <f32>(n1 + n2) * 0.085;

      let rv = r + noise;
      let gv = g - noise * 0.75;
      let bv = b + noise * 0.5;
      if (rv < 0.0) rv = 0.0;
      if (rv > 255.0) rv = 255.0;
      if (gv < 0.0) gv = 0.0;
      if (gv > 255.0) gv = 255.0;
      if (bv < 0.0) bv = 0.0;
      if (bv > 255.0) bv = 255.0;

      unchecked((rPlane[idx] = rv));
      unchecked((gPlane[idx] = gv));
      unchecked((bPlane[idx] = bv));
    }
  }
}
