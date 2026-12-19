// Second-order Goertzel IIR filter bank for ITU-T Q.23 / Q.24 DTMF tone decoding.
// Evaluates 8 fundamental bins (4 row + 4 col) plus 8 second-harmonic guard bins
// to reject speech false-positives.

export const SAMPLE_RATE: f64 = 8000.0;
export const BLOCK_SIZE: i32 = 205; // Standard 25.6 ms Goertzel block at 8 kHz
export const NUM_DTMF_BINS: i32 = 8;
export const TOTAL_BINS: i32 = 16; // 0..7 fundamental, 8..15 2nd harmonic

const TWO_PI: f64 = 6.28318530717958647692;

// Static linear-memory arrays (zero GC allocations)
// Row frequencies: 697, 770, 852, 941 Hz
// Col frequencies: 1209, 1336, 1477, 1633 Hz
const BIN_FREQS: usize = memory.data<f64>([
  697.0, 770.0, 852.0, 941.0, 1209.0, 1336.0, 1477.0, 1633.0,
  1394.0, 1540.0, 1704.0, 1882.0, 2418.0, 2672.0, 2954.0, 3266.0
]);

const COEFFS: usize = memory.data(TOTAL_BINS * 8);
const S1_STATE: usize = memory.data(TOTAL_BINS * 8);
const S2_STATE: usize = memory.data(TOTAL_BINS * 8);
const ENERGIES: usize = memory.data(TOTAL_BINS * 8);

// ASCII keypad table [row * 4 + col]
const KEYPAD: usize = memory.data<u8>([
  49, 50, 51, 65, // '1', '2', '3', 'A'
  52, 53, 54, 66, // '4', '5', '6', 'B'
  55, 56, 57, 67, // '7', '8', '9', 'C'
  42, 48, 35, 68  // '*', '0', '#', 'D'
]);

export function initGoertzelCoeffs(): void {
  const n = <f64>BLOCK_SIZE;
  for (let b: i32 = 0; b < TOTAL_BINS; b++) {
    const f = load<f64>(BIN_FREQS + <usize>(b << 3));
    const k = Math.round((n * f) / SAMPLE_RATE);
    const omega = (TWO_PI * k) / n;
    const coeff = 2.0 * Math.cos(omega);
    store<f64>(COEFFS + <usize>(b << 3), coeff);
  }
}

export function getBinFreq(b: i32): f64 {
  return load<f64>(BIN_FREQS + <usize>(b << 3));
}

export function getBinEnergy(b: i32): f64 {
  return load<f64>(ENERGIES + <usize>(b << 3));
}

// Evaluates all 16 Goertzel bins across a block of BLOCK_SIZE samples at framePtr.
// Returns detected ASCII key code (e.g. '1'..'D') or 0 if silence/invalid/speech.
export function detectDtmfBlock(framePtr: usize): i32 {
  for (let b: i32 = 0; b < TOTAL_BINS; b++) {
    store<f64>(S1_STATE + <usize>(b << 3), 0.0);
    store<f64>(S2_STATE + <usize>(b << 3), 0.0);
  }

  let totalEnergy: f64 = 0.0;
  for (let i: i32 = 0; i < BLOCK_SIZE; i++) {
    const x = load<f64>(framePtr + <usize>(i << 3));
    totalEnergy += x * x;

    for (let b: i32 = 0; b < TOTAL_BINS; b++) {
      const off = <usize>(b << 3);
      const c = load<f64>(COEFFS + off);
      const s1 = load<f64>(S1_STATE + off);
      const s2 = load<f64>(S2_STATE + off);
      const s0 = x + c * s1 - s2;
      store<f64>(S2_STATE + off, s1);
      store<f64>(S1_STATE + off, s0);
    }
  }

  // Minimum frame energy threshold (reject silence/quiet noise)
  if (totalEnergy < 0.25) {
    for (let b: i32 = 0; b < TOTAL_BINS; b++) {
      store<f64>(ENERGIES + <usize>(b << 3), 0.0);
    }
    return 0;
  }

  for (let b: i32 = 0; b < TOTAL_BINS; b++) {
    const off = <usize>(b << 3);
    const c = load<f64>(COEFFS + off);
    const s1 = load<f64>(S1_STATE + off);
    const s2 = load<f64>(S2_STATE + off);
    const power = s1 * s1 + s2 * s2 - c * s1 * s2;
    store<f64>(ENERGIES + off, power > 0.0 ? power : 0.0);
  }

  // Find peak & runner-up in row group (0..3) and col group (4..7)
  let rowBest: i32 = 0;
  let rowMax: f64 = -1.0;
  let rowSecond: f64 = 0.0;
  for (let r: i32 = 0; r < 4; r++) {
    const e = load<f64>(ENERGIES + <usize>(r << 3));
    if (e > rowMax) {
      rowSecond = rowMax > 0.0 ? rowMax : 0.0;
      rowMax = e;
      rowBest = r;
    } else if (e > rowSecond) {
      rowSecond = e;
    }
  }

  let colBest: i32 = 0;
  let colMax: f64 = -1.0;
  let colSecond: f64 = 0.0;
  for (let c: i32 = 0; c < 4; c++) {
    const e = load<f64>(ENERGIES + <usize>((c + 4) << 3));
    if (e > colMax) {
      colSecond = colMax > 0.0 ? colMax : 0.0;
      colMax = e;
      colBest = c;
    } else if (e > colSecond) {
      colSecond = e;
    }
  }

  // Peak-to-second-highest bin SNR dominance (> 6x power = ~7.8 dB)
  if (rowMax < 6.0 * rowSecond || colMax < 6.0 * colSecond) {
    return 0;
  }

  // Twist check: rowMax / colMax must be within +/- 8 dB (factor ~6.3 in power)
  if (rowMax > 6.3 * colMax || colMax > 6.3 * rowMax) {
    return 0;
  }

  // Second-harmonic speech immunity check: fundamental must exceed 2nd harmonic by > 4x
  const rowHarm2 = load<f64>(ENERGIES + <usize>((rowBest + 8) << 3));
  const colHarm2 = load<f64>(ENERGIES + <usize>((colBest + 12) << 3));
  if (rowMax < 4.0 * rowHarm2 || colMax < 4.0 * colHarm2) {
    return 0;
  }

  // Combined DTMF pair energy must account for >= 40% of total Parseval energy (N/2 * sum x^2)
  const parseval = 0.5 * (<f64>BLOCK_SIZE) * totalEnergy;
  if ((rowMax + colMax) < 0.40 * parseval) {
    return 0;
  }

  return <i32>load<u8>(KEYPAD + <usize>((rowBest << 2) + colBest));
}
