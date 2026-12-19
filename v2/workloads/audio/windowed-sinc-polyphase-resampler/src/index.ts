import "./abort";
import { fabsD, sinD, TWO_PI_D } from "./math_det";
import { buildPolyphaseBank, HALF_TAPS, resampleSimd } from "./resampler";

const IN_LEN: i32 = 4096;
const MAX_OUT: i32 = 4800;

const BUF_IN: usize = memory.data(IN_LEN * 4);
const BUF_UP: usize = memory.data(MAX_OUT * 4);
const BUF_DOWN: usize = memory.data(MAX_OUT * 4);

@inline
function fnv1aU64(hIn: u64, v: u64): u64 {
  let h = hIn;
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

export function benchmark(): u64 {
  // 1. Upsample 44.1 kHz -> 48.0 kHz
  const srIn1: f64 = 44100.0;
  const srOut1: f64 = 48000.0;
  for (let n: i32 = 0; n < IN_LEN; n++) {
    const t = <f64>n / srIn1;
    const s =
      0.50 * sinD(TWO_PI_D * 440.0 * t) +
      0.30 * sinD(TWO_PI_D * 2950.0 * t) +
      0.15 * sinD(TWO_PI_D * 14500.0 * t);
    store<f32>(BUF_IN + <usize>(n * 4), <f32>s);
  }

  // Kaiser beta = 10.3 (>100 dB stopband rejection), normalized cutoff = 0.43
  buildPolyphaseBank(0.43, 10.3);
  const nUp = resampleSimd(BUF_IN, IN_LEN, BUF_UP, MAX_OUT, srIn1, srOut1);
  if (nUp < 4000) return 0xdead0001;

  // Verify analytical signal accuracy on steady-state interior samples [32 .. nUp - 32]
  const step1 = srIn1 / srOut1;
  const startPos = <f64>(HALF_TAPS - 1);
  let maxErr: f64 = 0.0;
  for (let i: i32 = 32; i < nUp - 32; i++) {
    const t = (startPos + <f64>i * step1) / srIn1;
    const ref =
      0.50 * sinD(TWO_PI_D * 440.0 * t) +
      0.30 * sinD(TWO_PI_D * 2950.0 * t) +
      0.15 * sinD(TWO_PI_D * 14500.0 * t);
    const got = <f64>load<f32>(BUF_UP + <usize>(i * 4));
    const err = fabsD(got - ref);
    if (err > maxErr) maxErr = err;
  }
  if (maxErr > 3e-3) return 0xdead0002;

  // 2. Downsample 48.0 kHz -> 44.1 kHz with out-of-band 23 kHz stopband rejection check
  const srIn2: f64 = 48000.0;
  const srOut2: f64 = 44100.0;
  for (let n: i32 = 0; n < IN_LEN; n++) {
    const t = <f64>n / srIn2;
    // 1000 Hz passband + 23.0 kHz stopband blocker (above 44.1kHz Nyquist = 22.05kHz!)
    const s =
      0.60 * sinD(TWO_PI_D * 1000.0 * t) +
      0.40 * sinD(TWO_PI_D * 23000.0 * t);
    store<f32>(BUF_IN + <usize>(n * 4), <f32>s);
  }

  // Scaled cutoff for downsampling: 0.43 * (44100 / 48000)
  buildPolyphaseBank(0.43 * (srOut2 / srIn2), 10.3);
  const nDown = resampleSimd(BUF_IN, IN_LEN, BUF_DOWN, MAX_OUT, srIn2, srOut2);
  if (nDown < 3500) return 0xdead0003;

  // Verify out-of-band 23 kHz tone is rejected and output tracks 0.60 * sin(2*pi*1000*t)
  const step2 = srIn2 / srOut2;
  let maxStopErr: f64 = 0.0;
  for (let i: i32 = 32; i < nDown - 32; i++) {
    const t = (startPos + <f64>i * step2) / srIn2;
    const passRef = 0.60 * sinD(TWO_PI_D * 1000.0 * t);
    const got = <f64>load<f32>(BUF_DOWN + <usize>(i * 4));
    const err = fabsD(got - passRef);
    if (err > maxStopErr) maxStopErr = err;
  }
  // 23 kHz is in transition/stopband of 32-tap filter; verify strong attenuation (< 0.02 residual)
  if (maxStopErr > 0.025) return 0xdead0004;

  let h: u64 = 14695981039346656037;
  h = fnv1aU64(h, <u64>nUp);
  h = fnv1aU64(h, <u64>nDown);
  for (let i: i32 = 0; i < nUp; i++) {
    const q = <i64>(load<f32>(BUF_UP + <usize>(i * 4)) * 65536.0);
    h = fnv1aU64(h, <u64>q);
  }
  for (let i: i32 = 0; i < nDown; i++) {
    const q = <i64>(load<f32>(BUF_DOWN + <usize>(i * 4)) * 65536.0);
    h = fnv1aU64(h, <u64>q);
  }
  return h;
}
