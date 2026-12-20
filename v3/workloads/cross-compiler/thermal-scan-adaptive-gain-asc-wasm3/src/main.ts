// Blend calibrated and saturation-safe samples using a per-pixel defect mask.
const dark = new StaticArray<i32>(128);
const gain = new StaticArray<i32>(128);
const raw = new StaticArray<i32>(128);
const mask = new StaticArray<i32>(128);
const report = new StaticArray<i32>(16);

export function benchmark(): i32 {
  let digest: i32 = 17;
  for (let frame: i32 = 0; frame < 32; frame++) {
    for (let x: i32 = 0; x < 128; x++) {
      unchecked(dark[x] = 80 + (11 * x + 5 * frame) % 240);
      unchecked(gain[x] = 4 + (x / 8 + frame) % 7);
    }
    for (let band: i32 = 0; band < 16; band++) unchecked(report[band] = 0);
    for (let y: i32 = 0; y < 128; y++) {
      // Unpack sensor samples by scanline before applying derived calibration.
      for (let x: i32 = 0; x < 128; x++) {
        unchecked(raw[x] = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096);
        const hotspot = (29 * x + 17 * y + 7 * frame) % 119 < 21;
        unchecked(mask[x] = hotspot ? -1 : 0);
      }
      for (let x: i32 = 0; x < 128; x += 4) {
        const byteOffset = <usize>x << 2;
        const pixels = v128.load(changetype<usize>(raw) + byteOffset);
        const offset = v128.load(changetype<usize>(dark) + byteOffset);
        const multiplier = v128.load(changetype<usize>(gain) + byteOffset);
        const defects = v128.load(changetype<usize>(mask) + byteOffset);
        const linear = i32x4.max_s(i32x4.splat(0), i32x4.sub(pixels, offset));
        const standard = i32x4.shr_u(i32x4.mul(linear, multiplier), 3);
        const saturated = i32x4.add(i32x4.shr_u(linear, 2), i32x4.splat(704));
        // The masks are all-zero or all-one within each 32-bit lane.
        const calibrated = i32x4.relaxed_laneselect(saturated, standard, defects);
        const limited = i32x4.min_s(calibrated, i32x4.splat(4095));
        const sum = i32x4.extract_lane(limited, 0) + i32x4.extract_lane(limited, 1)
          + i32x4.extract_lane(limited, 2) + i32x4.extract_lane(limited, 3);
        const band = x >> 3;
        unchecked(report[band] += sum);
      }
    }
    for (let band: i32 = 0; band < 16; band++) {
      digest = (31 * digest + unchecked(report[band])) % 16777213;
    }
  }
  return digest;
}
