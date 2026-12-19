import "./abort";
import { CLEAN_PTR, CLIPPED_PTR, RESTORED_PTR, TRACK_LEN } from "./arena";
import { DeclipStats, detectAndRestoreClippedRuns } from "./hermite";
import { simdComputeMse, simdHardClipTrack } from "./simd_declip";

function fnvMix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Synthesizes a 16,384-sample dynamic master track (brass swells, synth bass,
 * and percussive transients exceeding 1.0 peak amplitude) into CLEAN_PTR.
 */
function synthesizeHotAudioTrack(): void {
  const sr: f32 = 44100.0;
  const twoPi: f32 = <f32>6.283185307179586;

  for (let i: i32 = 0; i < TRACK_LEN; i++) {
    const t = <f32>i / sr;
    const beatPhase = <f32>(i & 2047) / sr;
    const kickEnv = Mathf.exp(-beatPhase * <f32>26.0);
    const kickFreq = <f32>52.0 + <f32>90.0 * Mathf.exp(-beatPhase * <f32>45.0);
    const kick = <f32>0.58 * kickEnv * Mathf.sin(twoPi * kickFreq * t);

    // Rich overdriven synth/brass harmonics whose crests exceed CLIP_THRESH=0.72
    const f0: f32 = ((i >> 12) & 1) == 0 ? <f32>146.83 : <f32>174.61;
    const swell = <f32>0.75 + <f32>0.35 * Mathf.sin(twoPi * <f32>2.8 * t);
    const brass =
      swell *
      (<f32>0.44 * Mathf.sin(twoPi * f0 * t) +
        <f32>0.22 * Mathf.sin(twoPi * <f32>2.0 * f0 * t + <f32>0.3) +
        <f32>0.11 * Mathf.sin(twoPi * <f32>3.0 * f0 * t + <f32>0.8));

    const sample = kick + brass;
    store<f32>(CLEAN_PTR + <usize>(i << 2), sample);
  }
}

export function benchmark(): u64 {
  synthesizeHotAudioTrack();

  const clippedCount = simdHardClipTrack(CLEAN_PTR, CLIPPED_PTR, TRACK_LEN);

  const stats = new DeclipStats();
  detectAndRestoreClippedRuns(stats);

  const mseBefore = simdComputeMse(CLEAN_PTR, CLIPPED_PTR, 16, TRACK_LEN - 16);
  const mseAfter = simdComputeMse(CLEAN_PTR, RESTORED_PTR, 16, TRACK_LEN - 16);

  let h: u64 = 14695981039346656037;
  h = fnvMix64(h, <u64>clippedCount);
  h = fnvMix64(h, <u64>stats.runCount);
  h = fnvMix64(h, <u64>stats.repairedSamples);
  h = fnvMix64(h, <u64><i32>(stats.maxRestoredPeak * <f32>4096.0));
  h = fnvMix64(h, <u64><i64>(mseBefore * 1000000.0));
  h = fnvMix64(h, <u64><i64>(mseAfter * 1000000.0));

  // Quantize restored audio to 13-bit fixed-point units for cross-engine FMA exactness
  for (let i: i32 = 0; i < TRACK_LEN; i += 4) {
    const v = load<f32>(RESTORED_PTR + <usize>(i << 2));
    const q = <i64>Mathf.round(v * <f32>4096.0);
    h = (h ^ <u64>q) * 1099511628211;
  }

  return h;
}
