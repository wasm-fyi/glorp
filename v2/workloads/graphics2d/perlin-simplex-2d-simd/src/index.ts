import "./abort";
import { fbmPerlin4x, fbmSimplex4x, initNoiseTables } from "./noise";

const WIDTH: i32 = 256;
const HEIGHT: i32 = 256;
const TEX_BUF: usize = memory.data(WIDTH * HEIGHT);

export function benchmark(): u64 {
  initNoiseTables();

  const scale = f32x4.splat(0.03125); // 1/32
  const laneOff = f32x4(0.0, 1.0, 2.0, 3.0);
  const offQx = f32x4.splat(5.2);
  const offQy = f32x4.splat(1.3);
  const offRx = f32x4.splat(1.7);
  const offRy = f32x4.splat(9.2);
  const warpGain = f32x4.splat(2.8);
  const half = f32x4.splat(0.5);
  const c255 = f32x4.splat(255.0);
  const zero = f32x4.splat(0.0);

  for (let y: i32 = 0; y < HEIGHT; y++) {
    const py = f32x4.mul(f32x4.splat(<f32>y), scale);
    const rowPtr = TEX_BUF + <usize>(y * WIDTH);
    for (let x: i32 = 0; x < WIDTH; x += 4) {
      const px = f32x4.mul(f32x4.add(f32x4.splat(<f32>x), laneOff), scale);

      // Domain-warped 2D Simplex + Perlin fBm synthesis
      const qx = fbmSimplex4x(px, py);
      const qy = fbmSimplex4x(f32x4.add(px, offQx), f32x4.add(py, offQy));

      const wx = f32x4.add(px, f32x4.mul(warpGain, qx));
      const wy = f32x4.add(py, f32x4.mul(warpGain, qy));

      const sVal = fbmSimplex4x(f32x4.add(wx, offRx), f32x4.add(wy, offRy));
      const pVal = fbmPerlin4x(wx, wy);

      // Blend Simplex & Perlin warped fields and map [-1, 1] -> [0, 255]
      const blended = f32x4.add(
        f32x4.mul(f32x4.add(f32x4.mul(sVal, half), f32x4.mul(pVal, half)), half),
        half
      );
      const scaled = f32x4.min(f32x4.max(f32x4.mul(blended, c255), zero), c255);
      const ints = i32x4.trunc_sat_f32x4_s(scaled);

      store<u8>(rowPtr + <usize>x, <u8>i32x4.extract_lane(ints, 0));
      store<u8>(rowPtr + <usize>(x + 1), <u8>i32x4.extract_lane(ints, 1));
      store<u8>(rowPtr + <usize>(x + 2), <u8>i32x4.extract_lane(ints, 2));
      store<u8>(rowPtr + <usize>(x + 3), <u8>i32x4.extract_lane(ints, 3));
    }
  }

  let h: u64 = 14695981039346656037;
  const total = WIDTH * HEIGHT;
  for (let i: i32 = 0; i < total; i++) {
    h ^= <u64>load<u8>(TEX_BUF + <usize>i);
    h *= 1099511628211;
  }
  return h;
}
