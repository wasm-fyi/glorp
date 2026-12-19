import { RING_STATE_BYTES, ringInit, ringMean, ringPush, ringReset, ringStddev } from "./ring_buffer";

// EMA state (48 bytes):
//   0: period (i32), 4: count (i32), 8: ready (i32),
//  16: alpha (f64), 24: oneMinusAlpha (f64), 32: seedSum (f64), 40: value (f64)
export const EMA_BYTES: i32 = 48;

export function emaInit(ptr: usize, period: i32): void {
  const alpha = 2.0 / (<f64>period + 1.0);
  store<i32>(ptr, period);
  store<f64>(ptr + 16, alpha);
  store<f64>(ptr + 24, 1.0 - alpha);
  emaReset(ptr);
}

export function emaReset(ptr: usize): void {
  store<i32>(ptr + 4, 0);
  store<i32>(ptr + 8, 0);
  store<f64>(ptr + 32, 0.0);
  store<f64>(ptr + 40, 0.0);
}

@inline
export function emaUpdate(ptr: usize, price: f64): f64 {
  const ready = load<i32>(ptr + 8);
  if (ready == 0) {
    const period = load<i32>(ptr);
    const seedSum = load<f64>(ptr + 32) + price;
    const count = load<i32>(ptr + 4) + 1;
    store<f64>(ptr + 32, seedSum);
    store<i32>(ptr + 4, count);
    let val: f64;
    if (count == period) {
      val = seedSum / <f64>period;
      store<i32>(ptr + 8, 1);
    } else {
      val = seedSum / <f64>count;
    }
    store<f64>(ptr + 40, val);
    return val;
  }
  const val = load<f64>(ptr + 16) * price + load<f64>(ptr + 24) * load<f64>(ptr + 40);
  store<f64>(ptr + 40, val);
  return val;
}

@inline
export function emaReady(ptr: usize): bool {
  return load<i32>(ptr + 8) != 0;
}

// MACD state: 3 EMAs (144 bytes) + 48 bytes metadata = 192 bytes
// offsets after 144:
//  144: macdLine (f64), 152: signalLine (f64), 160: histogram (f64), 168: prevHistogram (f64)
//  176: bullCrossovers (i32), 180: bearCrossovers (i32), 184: ready (i32)
export const MACD_BYTES: i32 = 192;

export function macdInit(ptr: usize, fastP: i32, slowP: i32, sigP: i32): void {
  emaInit(ptr, fastP);
  emaInit(ptr + EMA_BYTES, slowP);
  emaInit(ptr + EMA_BYTES * 2, sigP);
  macdReset(ptr);
}

export function macdReset(ptr: usize): void {
  emaReset(ptr);
  emaReset(ptr + EMA_BYTES);
  emaReset(ptr + EMA_BYTES * 2);
  store<f64>(ptr + 144, 0.0);
  store<f64>(ptr + 152, 0.0);
  store<f64>(ptr + 160, 0.0);
  store<f64>(ptr + 168, 0.0);
  store<i32>(ptr + 176, 0);
  store<i32>(ptr + 180, 0);
  store<i32>(ptr + 184, 0);
}

@inline
export function macdUpdate(ptr: usize, close: f64): f64 {
  const fastVal = emaUpdate(ptr, close);
  const slowPtr = ptr + EMA_BYTES;
  const sigPtr = ptr + EMA_BYTES * 2;
  const slowVal = emaUpdate(slowPtr, close);
  const macdLine = fastVal - slowVal;
  store<f64>(ptr + 144, macdLine);
  if (!emaReady(slowPtr)) {
    return 0.0;
  }
  const sigVal = emaUpdate(sigPtr, macdLine);
  store<f64>(ptr + 152, sigVal);
  if (emaReady(sigPtr)) {
    const nextHist = macdLine - sigVal;
    const prevHist = load<f64>(ptr + 160);
    if (load<i32>(ptr + 184) != 0) {
      if (prevHist <= 0.0 && nextHist > 0.0) {
        store<i32>(ptr + 176, load<i32>(ptr + 176) + 1);
      } else if (prevHist >= 0.0 && nextHist < 0.0) {
        store<i32>(ptr + 180, load<i32>(ptr + 180) + 1);
      }
    }
    store<f64>(ptr + 168, prevHist);
    store<f64>(ptr + 160, nextHist);
    store<i32>(ptr + 184, 1);
    return nextHist;
  }
  return 0.0;
}

// Wilder RSI state (64 bytes):
//   0: period (i32), 4: count (i32), 8: hasPrev (i32), 12: ready (i32)
//  16: prevClose (f64), 24: gainSum (f64), 32: lossSum (f64)
//  40: avgGain (f64), 48: avgLoss (f64), 56: rsi (f64)
//  64: overboughtHits (i32), 68: oversoldHits (i32)
export const RSI_BYTES: i32 = 72;

export function rsiInit(ptr: usize, period: i32): void {
  store<i32>(ptr, period);
  rsiReset(ptr);
}

export function rsiReset(ptr: usize): void {
  store<i32>(ptr + 4, 0);
  store<i32>(ptr + 8, 0);
  store<i32>(ptr + 12, 0);
  store<f64>(ptr + 16, 0.0);
  store<f64>(ptr + 24, 0.0);
  store<f64>(ptr + 32, 0.0);
  store<f64>(ptr + 40, 0.0);
  store<f64>(ptr + 48, 0.0);
  store<f64>(ptr + 56, 50.0);
  store<i32>(ptr + 64, 0);
  store<i32>(ptr + 68, 0);
}

@inline
export function rsiUpdate(ptr: usize, close: f64): f64 {
  if (load<i32>(ptr + 8) == 0) {
    store<f64>(ptr + 16, close);
    store<i32>(ptr + 8, 1);
    return 50.0;
  }
  const prevClose = load<f64>(ptr + 16);
  const delta = close - prevClose;
  store<f64>(ptr + 16, close);
  const gain = delta > 0.0 ? delta : 0.0;
  const loss = delta < 0.0 ? -delta : 0.0;

  const period = load<i32>(ptr);
  let avgGain: f64;
  let avgLoss: f64;

  if (load<i32>(ptr + 12) == 0) {
    const gSum = load<f64>(ptr + 24) + gain;
    const lSum = load<f64>(ptr + 32) + loss;
    const count = load<i32>(ptr + 4) + 1;
    store<f64>(ptr + 24, gSum);
    store<f64>(ptr + 32, lSum);
    store<i32>(ptr + 4, count);
    if (count < period) {
      return 50.0;
    }
    avgGain = gSum / <f64>period;
    avgLoss = lSum / <f64>period;
    store<i32>(ptr + 12, 1);
  } else {
    const p = <f64>period;
    const pm1 = p - 1.0;
    avgGain = (load<f64>(ptr + 40) * pm1 + gain) / p;
    avgLoss = (load<f64>(ptr + 48) * pm1 + loss) / p;
  }

  store<f64>(ptr + 40, avgGain);
  store<f64>(ptr + 48, avgLoss);

  let rsi: f64;
  if (avgLoss <= 1e-12 && avgGain <= 1e-12) {
    rsi = 50.0;
  } else if (avgLoss <= 1e-12) {
    rsi = 100.0;
  } else if (avgGain <= 1e-12) {
    rsi = 0.0;
  } else {
    const rs = avgGain / avgLoss;
    rsi = 100.0 - 100.0 / (1.0 + rs);
  }

  store<f64>(ptr + 56, rsi);
  if (rsi >= 70.0) store<i32>(ptr + 64, load<i32>(ptr + 64) + 1);
  if (rsi <= 30.0) store<i32>(ptr + 68, load<i32>(ptr + 68) + 1);
  return rsi;
}

// ATR state (48 bytes):
//   0: period (i32), 4: count (i32), 8: hasPrev (i32), 12: ready (i32)
//  16: prevClose (f64), 24: trSum (f64), 32: atr (f64), 40: lastTr (f64)
export const ATR_BYTES: i32 = 48;

export function atrInit(ptr: usize, period: i32): void {
  store<i32>(ptr, period);
  atrReset(ptr);
}

export function atrReset(ptr: usize): void {
  store<i32>(ptr + 4, 0);
  store<i32>(ptr + 8, 0);
  store<i32>(ptr + 12, 0);
  store<f64>(ptr + 16, 0.0);
  store<f64>(ptr + 24, 0.0);
  store<f64>(ptr + 32, 0.0);
  store<f64>(ptr + 40, 0.0);
}

@inline
export function atrUpdate(ptr: usize, high: f64, low: f64, close: f64): f64 {
  let tr = high - low;
  if (load<i32>(ptr + 8) != 0) {
    const prevClose = load<f64>(ptr + 16);
    const hc = Math.abs(high - prevClose);
    const lc = Math.abs(low - prevClose);
    if (hc > tr) tr = hc;
    if (lc > tr) tr = lc;
  }
  store<f64>(ptr + 16, close);
  store<i32>(ptr + 8, 1);
  store<f64>(ptr + 40, tr);

  const period = load<i32>(ptr);
  let atr: f64;
  if (load<i32>(ptr + 12) == 0) {
    const trSum = load<f64>(ptr + 24) + tr;
    const count = load<i32>(ptr + 4) + 1;
    store<f64>(ptr + 24, trSum);
    store<i32>(ptr + 4, count);
    if (count == period) {
      atr = trSum / <f64>period;
      store<i32>(ptr + 12, 1);
    } else {
      atr = trSum / <f64>count;
    }
  } else {
    const p = <f64>period;
    atr = (load<f64>(ptr + 32) * (p - 1.0) + tr) / p;
  }
  store<f64>(ptr + 32, atr);
  return atr;
}

// Bollinger state: RING_STATE_BYTES (32) + numStd (f64) = 40 bytes
export const BB_BYTES: i32 = RING_STATE_BYTES + 8;

export function bbInit(ptr: usize, dataPtr: usize, period: i32, numStd: f64): void {
  ringInit(ptr, dataPtr, period);
  store<f64>(ptr + RING_STATE_BYTES, numStd);
}

export function bbReset(ptr: usize): void {
  ringReset(ptr);
}

@inline
export function bbUpdatePercentB(ptr: usize, close: f64): f64 {
  ringPush(ptr, close);
  const middle = ringMean(ptr);
  const sd = ringStddev(ptr);
  const band = load<f64>(ptr + RING_STATE_BYTES) * sd;
  const width = 2.0 * band;
  return width > 1e-12 ? (close - (middle - band)) / width : 0.5;
}
