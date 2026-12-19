import "./abort";
import { limiterProcessBlock, limiterReset, SAMPLE_RATE } from "./limiter";

const NUM_SAMPLES: i32 = 8192;
const IN_L: usize = memory.data(NUM_SAMPLES * 4);
const IN_R: usize = memory.data(NUM_SAMPLES * 4);
const OUT_L: usize = memory.data(NUM_SAMPLES * 4);
const OUT_R: usize = memory.data(NUM_SAMPLES * 4);
const PCM24_L: usize = memory.data(NUM_SAMPLES * 4);
const PCM24_R: usize = memory.data(NUM_SAMPLES * 4);

@inline
function cosPoly(xIn: f32): f32 {
  const PI: f32 = 3.14159265358979323846;
  const TWO_PI: f32 = 6.28318530717958647692;
  let x = xIn;
  while (x > PI) x -= TWO_PI;
  while (x < -PI) x += TWO_PI;
  let sign: f32 = 1.0;
  if (x > PI * 0.5) {
    x = PI - x;
    sign = -1.0;
  } else if (x < -PI * 0.5) {
    x = -PI - x;
    sign = -1.0;
  }
  const x2 = x * x;
  return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))));
}

@inline
function sinPoly(xIn: f32): f32 {
  return cosPoly(xIn - 1.5707963267948966);
}

function synthesizeMasterMix(): void {
  const TWO_PI: f32 = 6.28318530717958647692;
  for (let n: i32 = 0; n < NUM_SAMPLES; n++) {
    const t: f32 = <f32>n / SAMPLE_RATE;
    const kickEnv: f32 = (n % 2048) < 400 ? <f32>1.0 - <f32>(n % 2048) / <f32>400.0 : <f32>0.0;
    const kick: f32 = <f32>0.85 * kickEnv * sinPoly(TWO_PI * (<f32>55.0 + <f32>90.0 * kickEnv) * t);
    const padL: f32 = <f32>0.40 * sinPoly(TWO_PI * <f32>220.0 * t) + <f32>0.25 * cosPoly(TWO_PI * <f32>330.0 * t);
    const padR: f32 = <f32>0.38 * sinPoly(TWO_PI * <f32>221.5 * t) + <f32>0.27 * cosPoly(TWO_PI * <f32>329.0 * t);
    const snare: f32 = ((n % 4096) >= 1024 && (n % 4096) < 1120)
      ? <f32>0.95 * (<f32>1.0 - <f32>((n % 4096) - 1024) / <f32>96.0) * sinPoly(TWO_PI * <f32>980.0 * t)
      : <f32>0.0;

    const off = <usize>n << 2;
    store<f32>(IN_L + off, kick + padL + snare);
    store<f32>(IN_R + off, kick + padR - snare * <f32>0.8);
  }
}

export function benchmark(): u64 {
  limiterReset();
  synthesizeMasterMix();

  // -0.3 dBFS brickwall ceiling with +5.5 dB drive
  const ceiling: f32 = 0.96605088;
  const driveGain: f32 = 1.88364909;
  const maxPeak = limiterProcessBlock(IN_L, IN_R, OUT_L, OUT_R, NUM_SAMPLES, ceiling, driveGain);

  // Strict zero-overshoot verification
  if (maxPeak > ceiling + 0.0001) {
    return 0xDEAD0001;
  }

  // SIMD128 + saturating float-to-int 24-bit PCM quantization
  const scale24 = f32x4.splat(8388607.0);
  for (let i: i32 = 0; i < NUM_SAMPLES; i += 4) {
    const off = <usize>i << 2;
    const vl = f32x4.mul(v128.load(OUT_L + off), scale24);
    const vr = f32x4.mul(v128.load(OUT_R + off), scale24);
    v128.store(PCM24_L + off, i32x4.trunc_sat_f32x4_s(vl));
    v128.store(PCM24_R + off, i32x4.trunc_sat_f32x4_s(vr));
  }

  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const off = <usize>i << 2;
    const ql = load<u32>(PCM24_L + off);
    const qr = load<u32>(PCM24_R + off);
    h ^= <u64>ql;
    h *= 1099511628211;
    h ^= <u64>qr;
    h *= 1099511628211;
  }
  return h;
}
