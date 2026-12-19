import { TABLE_SIZE } from "./fft";
import { NUM_OCTAVES, NUM_FRAMES, loadMipmapSample } from "./wavetable";

@inline
function hermite4(xm1: f32, x0: f32, x1: f32, x2: f32, t: f32): f32 {
  const c0: f32 = x0;
  const c1: f32 = 0.5 * (x1 - xm1);
  const c2: f32 = xm1 - 2.5 * x0 + 2.0 * x1 - 0.5 * x2;
  const c3: f32 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1);
  return ((c3 * t + c2) * t + c1) * t + c0;
}

@inline
function sampleMipmapHermite(oct: i32, frame: i32, idx0: i32, frac: f32): f32 {
  const ym1: f32 = loadMipmapSample(oct, frame, idx0 - 1);
  const y0: f32 = loadMipmapSample(oct, frame, idx0);
  const y1: f32 = loadMipmapSample(oct, frame, idx0 + 1);
  const y2: f32 = loadMipmapSample(oct, frame, idx0 + 2);
  return hermite4(ym1, y0, y1, y2, frac);
}

export function evalWavetableOsc(phase: f32, phaseInc: f32, morphPos: f32): f32 {
  // Choose mipmap octave so highest harmonic stays below Nyquist (phaseInc * maxH <= 0.5)
  // For phaseInc = 1/1024 -> oct 0 (maxH=512). For phaseInc = 1/2 -> oct 9 (maxH=1).
  let octF: f32 = Mathf.log2(phaseInc * <f32>TABLE_SIZE);
  if (octF < 0.0) octF = 0.0;
  if (octF > <f32>(NUM_OCTAVES - 1)) octF = <f32>(NUM_OCTAVES - 1);

  const oct0: i32 = <i32>Mathf.floor(octF);
  const oct1: i32 = oct0 + 1 < NUM_OCTAVES ? oct0 + 1 : oct0;
  const octFrac: f32 = octF - <f32>oct0;

  let m: f32 = morphPos;
  if (m < 0.0) m = 0.0;
  if (m > <f32>(NUM_FRAMES - 1)) m = <f32>(NUM_FRAMES - 1);
  const f0: i32 = <i32>Mathf.floor(m);
  const f1: i32 = f0 + 1 < NUM_FRAMES ? f0 + 1 : f0;
  const fFrac: f32 = m - <f32>f0;

  const pos: f32 = phase * <f32>TABLE_SIZE;
  const idx0: i32 = <i32>Mathf.floor(pos);
  const frac: f32 = pos - <f32>idx0;

  const s00: f32 = sampleMipmapHermite(oct0, f0, idx0, frac);
  const s01: f32 = sampleMipmapHermite(oct0, f1, idx0, frac);
  const s0: f32 = s00 + (s01 - s00) * fFrac;

  if (oct1 == oct0 || octFrac <= 1e-5) {
    return s0;
  }

  const s10: f32 = sampleMipmapHermite(oct1, f0, idx0, frac);
  const s11: f32 = sampleMipmapHermite(oct1, f1, idx0, frac);
  const s1: f32 = s10 + (s11 - s10) * fFrac;
  return s0 + (s1 - s0) * octFrac;
}
