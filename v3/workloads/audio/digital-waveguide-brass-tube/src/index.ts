import "./abort";
import { LipState, lipReset, lipStepSample } from "./lip_ode";
import {
  BellFilter,
  bellConfigure,
  bellReflectAndRadiate,
  buildFlaredBoreProfile,
  simdBoreWaveEnergy,
} from "./simd_bore";

@external("bore_mem", "bore_reset")
declare function boreReset(): void;

@external("bore_mem", "bore_upload_profile")
declare function boreUploadProfile(reflSrc: usize, z0Src: usize, segs: i32): void;

@external("bore_mem", "bore_inject_mouthpiece")
declare function boreInjectMouthpiece(pFwd: f32): void;

@external("bore_mem", "bore_read_mouthpiece_back")
declare function boreReadMouthpieceBack(): f32;

@external("bore_mem", "bore_read_bell_fwd")
declare function boreReadBellFwd(segs: i32): f32;

@external("bore_mem", "bore_inject_bell_back")
declare function boreInjectBellBack(segs: i32, pBak: f32): void;

@external("bore_mem", "bore_scatter_step")
declare function boreScatterStep(segs: i32, damping: f32): void;

@external("bore_mem", "bore_snapshot_waves")
declare function boreSnapshotWaves(dstPf: usize, dstPb: usize, segs: i32): void;

const REFL_BUF_PTR: usize = memory.data(64 * 4);
const Z0_BUF_PTR: usize = memory.data(64 * 4);
const SNAP_PF_PTR: usize = memory.data(64 * 4);
const SNAP_PB_PTR: usize = memory.data(64 * 4);
const OUT_AUDIO_PTR: usize = memory.data(12288 * 4);

function fnvMix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Synthesizes one brass phrase (Trumpet or Trombone) across `totalSamples`
 * using the Kelly-Lochbaum multi-memory waveguide + lip ODE + flared bell filter.
 */
function renderBrassNote(
  lip: LipState,
  bell: BellFilter,
  segs: i32,
  lipFreq: f32,
  qFactor: f32,
  bellCutoff: f32,
  bellFlare: f32,
  throatRadius: f32,
  blowPressure: f32,
  startSample: i32,
  durSamples: i32
): f32 {
  const sr: f32 = 48000.0;
  const dt: f32 = <f32>1.0 / sr;

  buildFlaredBoreProfile(REFL_BUF_PTR, Z0_BUF_PTR, segs, bellFlare, throatRadius);
  boreUploadProfile(REFL_BUF_PTR, Z0_BUF_PTR, segs);
  lipReset(lip, lipFreq, qFactor, load<f32>(Z0_BUF_PTR));
  bellConfigure(bell, bellCutoff, sr);

  let energySum: f32 = 0.0;
  for (let n: i32 = 0; n < durSamples; n++) {
    // Expressive tonguing attack + release envelope
    const attack = n < 480 ? <f32>n / <f32>480.0 : <f32>1.0;
    const relStart = durSamples - 600;
    const release = n > relStart ? <f32>(durSamples - n) / <f32>600.0 : <f32>1.0;
    const vibrato = <f32>1.0 + <f32>0.018 * Mathf.sin(<f32>6.2831853 * <f32>5.5 * (<f32>n * dt));
    const pMouthTarget = blowPressure * attack * release * vibrato;

    // 1. Read returning wave at mouthpiece & step nonlinear lip valve ODE
    const pBackMp = boreReadMouthpieceBack();
    const pFwdMp = lipStepSample(lip, pMouthTarget, pBackMp, dt);
    boreInjectMouthpiece(pFwdMp);

    // 2. Read outgoing wave at flared bell & compute reflection + radiation
    const pFwdBell = boreReadBellFwd(segs);
    const bellPacked = bellReflectAndRadiate(bell, pFwdBell);
    const pBakBell = reinterpret<f32>(<u32>(bellPacked & 0xFFFFFFFF));
    const pRad = reinterpret<f32>(<u32>(bellPacked >> 32));
    boreInjectBellBack(segs, pBakBell);

    // 3. Sweep all Kelly-Lochbaum flared bore scattering junctions via tail-call
    boreScatterStep(segs, <f32>0.9965);

    store<f32>(OUT_AUDIO_PTR + <usize>((startSample + n) << 2), pRad);

    if ((n & 127) == 0) {
      boreSnapshotWaves(SNAP_PF_PTR, SNAP_PB_PTR, segs);
      energySum += simdBoreWaveEnergy(SNAP_PF_PTR, SNAP_PB_PTR, segs);
    }
  }
  return energySum;
}

export function benchmark(): u64 {
  boreReset();
  const lip = new LipState();
  const bell = new BellFilter();

  // 4-note brass phrase switching between Trumpet (shorter bore, bright bell)
  // and Trombone (longer bore, wide flared bell) across 12,288 samples (256 ms @ 48kHz)
  let eTotal: f32 = 0.0;
  eTotal += renderBrassNote(lip, bell, 24, <f32>233.08, <f32>5.8, <f32>1650.0, <f32>5.5, <f32>0.0058, <f32>0.62, 0, 3072);
  boreReset();
  eTotal += renderBrassNote(lip, bell, 18, <f32>349.23, <f32>6.4, <f32>1850.0, <f32>5.8, <f32>0.0058, <f32>0.74, 3072, 3072);
  boreReset();
  eTotal += renderBrassNote(lip, bell, 42, <f32>116.54, <f32>4.6, <f32>980.0, <f32>7.2, <f32>0.0082, <f32>0.58, 6144, 3072);
  boreReset();
  eTotal += renderBrassNote(lip, bell, 32, <f32>174.61, <f32>5.1, <f32>1150.0, <f32>7.0, <f32>0.0082, <f32>0.68, 9216, 3072);

  let h: u64 = 14695981039346656037;
  h = fnvMix64(h, <u64><i64>(eTotal * <f32>1024.0));

  for (let i: i32 = 0; i < 12288; i += 2) {
    const s = load<f32>(OUT_AUDIO_PTR + <usize>(i << 2));
    const q = <i64>Mathf.round(s * <f32>4096.0);
    h = (h ^ <u64>q) * 1099511628211;
  }
  return h;
}
