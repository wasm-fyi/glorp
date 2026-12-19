import { seedRng } from "./prng";
import { initWindowTables, WIN_HANN, WIN_TUKEY, WIN_BLACKMAN } from "./windows";
import { initSourceBuffer } from "./source_buf";
import {
  resetGrainPool,
  getPeakActiveCount,
  getTotalSpawned
} from "./grain_pool";
import { resetScheduler, renderCloudBlock } from "./cloud_engine";

const BLOCK_LEN: i32 = 512;
const BLOCKS_PER_SCENE: i32 = 16; // 8,192 frames per scene = 24,576 stereo frames total
const NUM_SCENES: i32 = 3;
const OUT_L: usize = memory.data(BLOCK_LEN * 8);
const OUT_R: usize = memory.data(BLOCK_LEN * 8);

// Scene parameter tables in static linear memory (zero heap allocations)
const S_DENSITY: usize = memory.data<f64>([240.0, 140.0, 380.0]);
const S_DUR_MS: usize = memory.data<f64>([95.0, 140.0, 48.0]);
const S_DUR_JITTER: usize = memory.data<f64>([0.25, 0.15, 0.40]);
const S_PITCH: usize = memory.data<f64>([2.0, 0.75, 1.25]);
const S_PITCH_SCATTER: usize = memory.data<f64>([0.04, 0.015, 0.18]);
const S_SCAN_RATE: usize = memory.data<f64>([0.25, 0.05, 1.40]);
const S_POS_JITTER: usize = memory.data<f64>([900.0, 420.0, 2200.0]);
const S_PAN_SPREAD: usize = memory.data<f64>([0.85, 0.65, 0.95]);
const S_AMP: usize = memory.data<f64>([0.14, 0.16, 0.18]);
const S_WIN: usize = memory.data<i32>([WIN_HANN, WIN_TUKEY, WIN_BLACKMAN]);
const S_CUBIC: usize = memory.data<u8>([1, 1, 0]);

function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

function quantize(v: f64): u64 {
  if (v > 2.0) v = 2.0;
  else if (v < -2.0) v = -2.0;
  const q = <i64>Math.round(v * 4194303.0);
  return <u64>q;
}

export function benchmark(): u64 {
  // Deterministic full reset for strict idempotency across calls
  initWindowTables();
  initSourceBuffer();
  seedRng(0x517CC1B727220A95);

  let checksum: u64 = 0xcbf29ce484222325;

  for (let s: i32 = 0; s < NUM_SCENES; s++) {
    const fOff = <usize>(s << 3);
    const density = load<f64>(S_DENSITY + fOff);
    const durMs = load<f64>(S_DUR_MS + fOff);
    const durJitter = load<f64>(S_DUR_JITTER + fOff);
    const pitch = load<f64>(S_PITCH + fOff);
    const pitchScatter = load<f64>(S_PITCH_SCATTER + fOff);
    const scanRate = load<f64>(S_SCAN_RATE + fOff);
    const posJitter = load<f64>(S_POS_JITTER + fOff);
    const panSpread = load<f64>(S_PAN_SPREAD + fOff);
    const amp = load<f64>(S_AMP + fOff);
    const winType = load<i32>(S_WIN + <usize>(s << 2));
    const useCubic = load<u8>(S_CUBIC + <usize>s) != 0;

    resetGrainPool();
    resetScheduler(1024.0 * (<f64>(s + 1)));

    let energy: f64 = 0.0;
    let stereoDiff: f64 = 0.0;

    for (let blk: i32 = 0; blk < BLOCKS_PER_SCENE; blk++) {
      renderCloudBlock(
        density,
        durMs,
        durJitter,
        pitch,
        pitchScatter,
        scanRate,
        posJitter,
        panSpread,
        amp,
        winType,
        useCubic,
        OUT_L,
        OUT_R,
        BLOCK_LEN
      );

      for (let i: i32 = 0; i < BLOCK_LEN; i++) {
        const off = <usize>(i << 3);
        const l = load<f64>(OUT_L + off);
        const r = load<f64>(OUT_R + off);
        energy += l * l + r * r;
        stereoDiff += Math.abs(l - r);

        if ((i & 7) == 0) {
          checksum = mix64(checksum, quantize(l));
          checksum = mix64(checksum, quantize(r));
        }
      }
    }

    const peakVoices = getPeakActiveCount();
    const spawned = getTotalSpawned();
    if (peakVoices < 10 || energy < 1.0 || stereoDiff < 1.0) {
      return 0xDEAD000700000000 | <u64>s;
    }
    checksum = mix64(checksum, <u64>peakVoices);
    checksum = mix64(checksum, spawned);
  }

  return checksum;
}
