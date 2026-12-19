// Deterministic stereo musical input generator & mastering bus (DC blocker + tilt EQ + limiter).

import { BLOCK_SIZE, detSin } from "./fft";

const SAMPLE_RATE: f64 = 44100.0;
const TWO_PI: f64 = 6.28318530717959647692;

// 6-voice polyphonic arpeggio state
const NUM_VOICES: i32 = 6;
const gVoicePhase = new StaticArray<f64>(NUM_VOICES);
const gVoiceModPhase = new StaticArray<f64>(NUM_VOICES);
const gVoiceFreq = new StaticArray<f64>(NUM_VOICES);
const gVoiceEnv = new StaticArray<f32>(NUM_VOICES);
const gVoicePan = new StaticArray<f32>(NUM_VOICES);

// Mastering bus filter states
let gRng: u32 = 0x9E3779B9;
let gDcXL: f32 = 0.0;
let gDcYL: f32 = 0.0;
let gDcXR: f32 = 0.0;
let gDcYR: f32 = 0.0;
let gTiltLpL: f32 = 0.0;
let gTiltLpR: f32 = 0.0;

export function resetAudioGen(): void {
  gRng = 0x9E3779B9;
  gDcXL = 0.0;
  gDcYL = 0.0;
  gDcXR = 0.0;
  gDcYR = 0.0;
  gTiltLpL = 0.0;
  gTiltLpR = 0.0;

  unchecked((gVoiceFreq[0] = 196.00));  // G3
  unchecked((gVoiceFreq[1] = 246.94));  // B3
  unchecked((gVoiceFreq[2] = 293.66));  // D4
  unchecked((gVoiceFreq[3] = 369.99));  // F#4
  unchecked((gVoiceFreq[4] = 440.00));  // A4
  unchecked((gVoiceFreq[5] = 587.33));  // D5

  for (let v: i32 = 0; v < NUM_VOICES; v++) {
    unchecked((gVoicePhase[v] = <f64>v * 0.41));
    unchecked((gVoiceModPhase[v] = <f64>v * 0.19));
    unchecked((gVoiceEnv[v] = 0.25 + 0.12 * <f32>v));
    unchecked((gVoicePan[v] = -0.75 + 0.30 * <f32>v));
  }
}

@inline
function nextNoise(): f32 {
  let s = gRng;
  s ^= s << 13;
  s ^= s >>> 17;
  s ^= s << 5;
  gRng = s;
  return (<f32>(s & 0xFFFF) / 32768.0) - 1.0;
}

export function generateInputBlock(
  blockIdx: i32,
  dryL: StaticArray<f32>,
  dryR: StaticArray<f32>
): void {
  // Retrigger rotating FM electric-piano notes every 8 blocks + crisp snare click every 12 blocks
  if ((blockIdx & 7) == 0) {
    const v = (blockIdx >>> 3) % NUM_VOICES;
    unchecked((gVoiceEnv[v] = 1.0));
  }
  const hasTransient = (blockIdx % 12) == 2;
  let clickEnv: f32 = hasTransient ? 0.85 : 0.0;

  const invSr: f64 = TWO_PI / SAMPLE_RATE;

  for (let s: i32 = 0; s < BLOCK_SIZE; s++) {
    let mixL: f32 = 0.0;
    let mixR: f32 = 0.0;

    for (let v: i32 = 0; v < NUM_VOICES; v++) {
      const f = unchecked(gVoiceFreq[v]);
      let p = unchecked(gVoicePhase[v]);
      let mp = unchecked(gVoiceModPhase[v]);
      let env = unchecked(gVoiceEnv[v]);

      const mod = <f64>(1.8 * env) * detSin(mp);
      const tone = <f32>detSin(p + mod) * env * 0.22;

      const pan = unchecked(gVoicePan[v]);
      const gL: f32 = 0.5 * (1.0 - pan);
      const gR: f32 = 0.5 * (1.0 + pan);
      mixL += tone * gL;
      mixR += tone * gR;

      p += f * invSr;
      if (p >= TWO_PI) p -= TWO_PI;
      mp += f * 3.01 * invSr;
      if (mp >= TWO_PI) mp -= TWO_PI;
      env *= 0.99965;

      unchecked((gVoicePhase[v] = p));
      unchecked((gVoiceModPhase[v] = mp));
      unchecked((gVoiceEnv[v] = env));
    }

    if (clickEnv > 0.001) {
      const burst = nextNoise() * clickEnv * 0.55;
      mixL += burst * 0.65;
      mixR += burst * 0.55;
      clickEnv *= 0.965;
    }

    unchecked((dryL[s] = mixL));
    unchecked((dryR[s] = mixR));
  }
}

@inline
function softClip(x: f32): f32 {
  const ax: f32 = Mathf.abs(x);
  if (ax <= <f32>0.8) return x;
  const over: f32 = ax - <f32>0.8;
  const y: f32 = <f32>0.8 + over / (<f32>1.0 + <f32>5.0 * over);
  return x < <f32>0.0 ? -y : y;
}

// Mix dry + convolved wet stereo signals, apply DC blocker + tilt tone + soft limiter,
// and return updated FNV-1a-64 checksum over quantized stereo PCM-16 output.
export function masterAndHashBlock(
  dryL: StaticArray<f32>,
  dryR: StaticArray<f32>,
  wetL: StaticArray<f32>,
  wetR: StaticArray<f32>,
  wetGain: f32,
  dryGain: f32,
  hash: u64
): u64 {
  let h = hash;
  let dcXL = gDcXL;
  let dcYL = gDcYL;
  let dcXR = gDcXR;
  let dcYR = gDcYR;
  let lpL = gTiltLpL;
  let lpR = gTiltLpR;

  for (let s: i32 = 0; s < BLOCK_SIZE; s++) {
    const rawL = unchecked(dryL[s]) * dryGain + unchecked(wetL[s]) * wetGain;
    const rawR = unchecked(dryR[s]) * dryGain + unchecked(wetR[s]) * wetGain;

    // High-pass DC blocker
    const hpL = rawL - dcXL + 0.995 * dcYL;
    dcXL = rawL;
    dcYL = hpL;

    const hpR = rawR - dcXR + 0.995 * dcYR;
    dcXR = rawR;
    dcYR = hpR;

    // Gentle studio tilt EQ (subtle warmth + sheen)
    lpL = 0.18 * hpL + 0.82 * lpL;
    lpR = 0.18 * hpR + 0.82 * lpR;
    const eqL = hpL + 0.12 * lpL;
    const eqR = hpR + 0.12 * lpR;

    const outL = softClip(eqL);
    const outR = softClip(eqR);

    let qL = <i32>Mathf.trunc(outL * 32767.0);
    let qR = <i32>Mathf.trunc(outR * 32767.0);
    if (qL < -32768) qL = -32768;
    if (qL > 32767) qL = 32767;
    if (qR < -32768) qR = -32768;
    if (qR > 32767) qR = 32767;

    const packed: u64 = ((<u64>(<u16>qL)) << 16) | (<u64>(<u16>qR));
    h ^= packed;
    h *= 1099511628211;
  }

  gDcXL = dcXL;
  gDcYL = dcYL;
  gDcXR = dcXR;
  gDcYR = dcYR;
  gTiltLpL = lpL;
  gTiltLpR = lpR;
  return h;
}
