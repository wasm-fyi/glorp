import {
  RING_STATE_BYTES,
  ringInit,
  ringMean,
  ringPush,
  ringReset,
} from "./ring_buffer";
import {
  ATR_BYTES,
  BB_BYTES,
  EMA_BYTES,
  MACD_BYTES,
  RSI_BYTES,
  atrInit,
  atrReset,
  atrUpdate,
  bbInit,
  bbReset,
  bbUpdatePercentB,
  emaInit,
  emaReady,
  emaReset,
  emaUpdate,
  macdInit,
  macdReset,
  macdUpdate,
  rsiInit,
  rsiReset,
  rsiUpdate,
} from "./indicators";
import { BARS_PTR, BAR_STRIDE, NUM_BARS, synthesizeBars } from "./synth";

const BB_BUF_PTR: usize = memory.data(20 * 8);
const RSI_WIN_PTR: usize = memory.data(14 * 8);

const EMA12_PTR: usize = memory.data(EMA_BYTES);
const EMA26_PTR: usize = memory.data(EMA_BYTES);
const EMA50_PTR: usize = memory.data(EMA_BYTES);
const EMA200_PTR: usize = memory.data(EMA_BYTES);
const MACD_PTR: usize = memory.data(MACD_BYTES);
const RSI14_PTR: usize = memory.data(RSI_BYTES);
const ATR14_PTR: usize = memory.data(ATR_BYTES);
const BB20_PTR: usize = memory.data(BB_BYTES);
const RSI_SMOOTH_PTR: usize = memory.data(RING_STATE_BYTES);

@inline
function fnv1a64u64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

@inline
function quantizeF64(x: f64, scale: f64): u64 {
  let v = x * scale;
  if (v > 1e15) v = 1e15;
  if (v < -1e15) v = -1e15;
  const rounded = v >= 0.0 ? v + 0.5 : v - 0.5;
  return <u64>(<i64>rounded);
}

function initAllIndicators(): void {
  emaInit(EMA12_PTR, 12);
  emaInit(EMA26_PTR, 26);
  emaInit(EMA50_PTR, 50);
  emaInit(EMA200_PTR, 200);
  macdInit(MACD_PTR, 12, 26, 9);
  rsiInit(RSI14_PTR, 14);
  atrInit(ATR14_PTR, 14);
  bbInit(BB20_PTR, BB_BUF_PTR, 20, 2.0);
  ringInit(RSI_SMOOTH_PTR, RSI_WIN_PTR, 14);
}

function resetAllIndicators(): void {
  emaReset(EMA12_PTR);
  emaReset(EMA26_PTR);
  emaReset(EMA50_PTR);
  emaReset(EMA200_PTR);
  macdReset(MACD_PTR);
  rsiReset(RSI14_PTR);
  atrReset(ATR14_PTR);
  bbReset(BB20_PTR);
  ringReset(RSI_SMOOTH_PTR);
}

function verifyIndicators(): bool {
  rsiReset(RSI14_PTR);
  macdReset(MACD_PTR);
  atrReset(ATR14_PTR);
  for (let i: i32 = 0; i < 40; i++) {
    rsiUpdate(RSI14_PTR, 100.0);
    macdUpdate(MACD_PTR, 100.0);
    atrUpdate(ATR14_PTR, 100.0, 100.0, 100.0);
  }
  if (Math.abs(load<f64>(RSI14_PTR + 56) - 50.0) > 1e-9) return false;
  if (Math.abs(load<f64>(MACD_PTR + 160)) > 1e-9) return false;
  if (Math.abs(load<f64>(ATR14_PTR + 32)) > 1e-9) return false;

  rsiReset(RSI14_PTR);
  macdReset(MACD_PTR);
  for (let i: i32 = 0; i < 40; i++) {
    const p = 100.0 + <f64>i * 1.5;
    rsiUpdate(RSI14_PTR, p);
    macdUpdate(MACD_PTR, p);
  }
  if (Math.abs(load<f64>(RSI14_PTR + 56) - 100.0) > 1e-9) return false;
  if (load<f64>(MACD_PTR + 144) <= 0.0) return false;
  return true;
}

export function benchmark(): u64 {
  initAllIndicators();
  if (!verifyIndicators()) {
    return 0xDEAD000100000001;
  }

  let checksum: u64 = 14695981039346656037;

  for (let asset: i32 = 0; asset < 3; asset++) {
    let seed: u64 = 0x9E3779B97F4A7C15;
    let basePrice: f64 = 150.0;
    let baseVol: f64 = 0.012;
    if (asset == 1) {
      seed = 0x517CC1B727220A95;
      basePrice = 1.085;
      baseVol = 0.0055;
    } else if (asset == 2) {
      seed = 0xBF58476D1CE4E5B9;
      basePrice = 42000.0;
      baseVol = 0.028;
    }

    synthesizeBars(seed, basePrice, baseVol);
    resetAllIndicators();

    let goldenCrosses: i32 = 0;
    let prevSpread50_200: f64 = 0.0;

    for (let i: i32 = 0; i < NUM_BARS; i++) {
      const ptr = BARS_PTR + (<usize>i * BAR_STRIDE);
      const high = load<f64>(ptr + 8);
      const low = load<f64>(ptr + 16);
      const close = load<f64>(ptr + 24);

      const e12 = emaUpdate(EMA12_PTR, close);
      const e26 = emaUpdate(EMA26_PTR, close);
      const e50 = emaUpdate(EMA50_PTR, close);
      emaUpdate(EMA200_PTR, close);
      const e200 = load<f64>(EMA200_PTR + 40);
      const hist = macdUpdate(MACD_PTR, close);
      const rsi = rsiUpdate(RSI14_PTR, close);
      const atr = atrUpdate(ATR14_PTR, high, low, close);
      const pctB = bbUpdatePercentB(BB20_PTR, close);
      ringPush(RSI_SMOOTH_PTR, rsi);

      if (emaReady(EMA200_PTR)) {
        const spread = e50 - e200;
        if (prevSpread50_200 <= 0.0 && spread > 0.0) {
          goldenCrosses++;
        }
        prevSpread50_200 = spread;
      }

      if ((i & 15) == 15) {
        const invBase = 1.0 / basePrice;
        checksum = fnv1a64u64(checksum, quantizeF64(e12 * invBase, 1000000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(e26 * invBase, 1000000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(hist * invBase, 1000000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(rsi, 10000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(atr * invBase, 1000000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(pctB, 100000.0));
        checksum = fnv1a64u64(checksum, quantizeF64(ringMean(RSI_SMOOTH_PTR), 10000.0));
      }
    }

    checksum = fnv1a64u64(checksum, <u64>load<i32>(MACD_PTR + 176));
    checksum = fnv1a64u64(checksum, <u64>load<i32>(MACD_PTR + 180));
    checksum = fnv1a64u64(checksum, <u64>load<i32>(RSI14_PTR + 64));
    checksum = fnv1a64u64(checksum, <u64>load<i32>(RSI14_PTR + 68));
    checksum = fnv1a64u64(checksum, <u64>goldenCrosses);
  }

  return checksum;
}
