import { TABLE_SIZE, fft1024, initFftTables } from "./fft";

export const NUM_OCTAVES: i32 = 10;
export const NUM_FRAMES: i32 = 8;

const BANK_BYTES: i32 = NUM_OCTAVES * NUM_FRAMES * TABLE_SIZE * 4;
const BANK_PTR: usize = memory.data(BANK_BYTES);

const SPEC_RE_PTR: usize = memory.data(TABLE_SIZE * 4);
const SPEC_IM_PTR: usize = memory.data(TABLE_SIZE * 4);
const WORK_RE_PTR: usize = memory.data(TABLE_SIZE * 4);
const WORK_IM_PTR: usize = memory.data(TABLE_SIZE * 4);

@inline
export function mipmapPtr(oct: i32, frame: i32): usize {
  return BANK_PTR + (<usize>((oct * NUM_FRAMES + frame) * TABLE_SIZE) << 2);
}

@inline
export function loadMipmapSample(oct: i32, frame: i32, idx: i32): f32 {
  const mIdx: i32 = idx & (TABLE_SIZE - 1);
  return load<f32>(mipmapPtr(oct, frame) + (<usize>mIdx << 2));
}

function synthesizeBaseFrame(frame: i32, rePtr: usize, imPtr: usize): void {
  const twoPi: f32 = <f32>(2.0 * Math.PI);
  for (let i: i32 = 0; i < TABLE_SIZE; i++) {
    const t: f32 = <f32>i / <f32>TABLE_SIZE;
    const p: f32 = twoPi * t;
    let v: f32 = 0.0;

    if (frame == 0) {
      // Rich sawtooth
      v = 1.0 - 2.0 * t;
    } else if (frame == 1) {
      // Asymmetric 22% pulse
      v = t < 0.22 ? 1.0 : -1.0;
    } else if (frame == 2) {
      // Resonant formant burst
      const env: f32 = Mathf.exp(-5.5 * t);
      v = env * Mathf.sin(11.0 * p) + 0.35 * Mathf.sin(p);
    } else if (frame == 3) {
      // FM brass
      v = Mathf.sin(p + 2.4 * Mathf.sin(2.0 * p) + 0.9 * Mathf.sin(5.0 * p));
    } else if (frame == 4) {
      // Hard-sync harmonic sweep
      const syncPhase: f32 = (t * 4.35) % 1.0;
      v = (1.0 - 2.0 * syncPhase) * (1.0 - 0.35 * t);
    } else if (frame == 5) {
      // Hollow odd-harmonic wavefold
      const s: f32 = 2.6 * Mathf.sin(p);
      v = Mathf.sin(s) + 0.25 * Mathf.cos(3.0 * p);
    } else if (frame == 6) {
      // Metallic inharmonic-like bell cluster
      v = 0.55 * Mathf.sin(p) +
          0.35 * Mathf.sin(3.0 * p) +
          0.25 * Mathf.sin(7.0 * p) +
          0.20 * Mathf.sin(11.0 * p) +
          0.15 * Mathf.sin(17.0 * p);
    } else {
      // Super-harmonic comb
      let acc: f32 = 0.0;
      for (let h: i32 = 1; h <= 24; h++) {
        const amp: f32 = 1.0 / (<f32>h * 0.85 + 0.15);
        acc += amp * Mathf.sin(<f32>h * p + 0.2 * <f32>h);
      }
      v = acc * 0.45;
    }

    store<f32>(rePtr + (<usize>i << 2), v);
    store<f32>(imPtr + (<usize>i << 2), 0.0);
  }
}

export function buildMipmapBank(): void {
  initFftTables();

  for (let f: i32 = 0; f < NUM_FRAMES; f++) {
    synthesizeBaseFrame(f, SPEC_RE_PTR, SPEC_IM_PTR);
    fft1024(SPEC_RE_PTR, SPEC_IM_PTR, false);

    // Zero DC bin so tables are strictly DC-free
    store<f32>(SPEC_RE_PTR, 0.0);
    store<f32>(SPEC_IM_PTR, 0.0);

    for (let oct: i32 = 0; oct < NUM_OCTAVES; oct++) {
      let maxH: i32 = (TABLE_SIZE >> 1) >> oct;
      if (maxH < 1) maxH = 1;
      const taperStart: i32 = maxH > 8 ? (maxH * 9) / 10 : maxH;

      for (let k: i32 = 0; k < TABLE_SIZE; k++) {
        const off: usize = <usize>k << 2;
        store<f32>(WORK_RE_PTR + off, 0.0);
        store<f32>(WORK_IM_PTR + off, 0.0);
      }

      for (let k: i32 = 1; k <= maxH; k++) {
        let gain: f32 = 1.0;
        if (k > taperStart && maxH > taperStart) {
          const u: f32 = <f32>(k - taperStart) / <f32>(maxH - taperStart + 1);
          gain = 0.5 * (1.0 + Mathf.cos(<f32>Math.PI * u));
        }

        const posOff: usize = <usize>k << 2;
        const negOff: usize = <usize>(TABLE_SIZE - k) << 2;

        store<f32>(WORK_RE_PTR + posOff, load<f32>(SPEC_RE_PTR + posOff) * gain);
        store<f32>(WORK_IM_PTR + posOff, load<f32>(SPEC_IM_PTR + posOff) * gain);
        if (k < TABLE_SIZE >> 1) {
          store<f32>(WORK_RE_PTR + negOff, load<f32>(SPEC_RE_PTR + negOff) * gain);
          store<f32>(WORK_IM_PTR + negOff, load<f32>(SPEC_IM_PTR + negOff) * gain);
        }
      }

      fft1024(WORK_RE_PTR, WORK_IM_PTR, true);

      let peak: f32 = 0.0;
      for (let i: i32 = 0; i < TABLE_SIZE; i++) {
        const a: f32 = Mathf.abs(load<f32>(WORK_RE_PTR + (<usize>i << 2)));
        if (a > peak) peak = a;
      }
      const scale: f32 = peak > 1e-6 ? (0.95 / peak) : 1.0;
      const dst: usize = mipmapPtr(oct, f);
      for (let i: i32 = 0; i < TABLE_SIZE; i++) {
        const off: usize = <usize>i << 2;
        store<f32>(dst + off, load<f32>(WORK_RE_PTR + off) * scale);
      }
    }
  }
}

export function getWorkRePtr(): usize { return WORK_RE_PTR; }
export function getWorkImPtr(): usize { return WORK_IM_PTR; }
