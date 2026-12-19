import { sampleVelocity } from "./field";

// Dormand-Prince RK45 Butcher tableau coefficients
const C2: f64 = 1.0 / 5.0;
const C3: f64 = 3.0 / 10.0;
const C4: f64 = 4.0 / 5.0;
const C5: f64 = 8.0 / 9.0;

const A21: f64 = 1.0 / 5.0;
const A31: f64 = 3.0 / 40.0;
const A32: f64 = 9.0 / 40.0;
const A41: f64 = 44.0 / 45.0;
const A42: f64 = -56.0 / 15.0;
const A43: f64 = 32.0 / 9.0;
const A51: f64 = 19372.0 / 6561.0;
const A52: f64 = -25360.0 / 2187.0;
const A53: f64 = 64448.0 / 6561.0;
const A54: f64 = -212.0 / 729.0;
const A61: f64 = 9017.0 / 3168.0;
const A62: f64 = -355.0 / 33.0;
const A63: f64 = 46732.0 / 5247.0;
const A64: f64 = 49.0 / 176.0;
const A65: f64 = -5103.0 / 18656.0;

const B1: f64 = 35.0 / 384.0;
const B3: f64 = 500.0 / 1113.0;
const B4: f64 = 125.0 / 192.0;
const B5: f64 = -2187.0 / 6784.0;
const B6: f64 = 11.0 / 84.0;

const E1: f64 = 71.0 / 57600.0;
const E3: f64 = -71.0 / 16695.0;
const E4: f64 = 71.0 / 1920.0;
const E5: f64 = -17253.0 / 339200.0;
const E6: f64 = 22.0 / 525.0;
const E7: f64 = -1.0 / 40.0;

const K_BUF_PTR: usize = memory.data(16 * 8);

@inline
function kAt(slot: i32): f64 {
  return load<f64>(K_BUF_PTR + (<usize>slot << 3));
}

@inline
function setK(slot: i32, val: f64): void {
  store<f64>(K_BUF_PTR + (<usize>slot << 3), val);
}

// Result layout at outPtr: [0]=x_end, [1]=y_end, [2]=arc_len, [3]=steps_taken
export function integrateRK45(
  x0: f64,
  y0: f64,
  tStart: f64,
  tEnd: f64,
  isStreamline: bool,
  tol: f64,
  outPtr: usize
): void {
  let x = x0;
  let y = y0;
  let t = tStart;
  const dir: f64 = tEnd >= tStart ? 1.0 : -1.0;
  const totalSpan = Math.abs(tEnd - tStart);
  let h = Math.min(0.15, totalSpan * 0.25) * dir;
  const hMin: f64 = 1e-4;
  const hMax: f64 = 0.35;

  let arcLen: f64 = 0.0;
  let steps: i32 = 0;
  const maxSteps: i32 = 512;

  sampleVelocity(x, y, isStreamline ? tStart : t, K_BUF_PTR, 0);

  while ((dir > 0.0 ? t < tEnd - 1e-12 : t > tEnd + 1e-12) && steps < maxSteps) {
    if (Math.abs(tEnd - t) < Math.abs(h)) {
      h = tEnd - t;
    }

    const k1x = kAt(0), k1y = kAt(1);
    const tEval2 = isStreamline ? tStart : (t + C2 * h);
    sampleVelocity(x + h * A21 * k1x, y + h * A21 * k1y, tEval2, K_BUF_PTR, 2);

    const k2x = kAt(2), k2y = kAt(3);
    const tEval3 = isStreamline ? tStart : (t + C3 * h);
    sampleVelocity(
      x + h * (A31 * k1x + A32 * k2x),
      y + h * (A31 * k1y + A32 * k2y),
      tEval3, K_BUF_PTR, 4
    );

    const k3x = kAt(4), k3y = kAt(5);
    const tEval4 = isStreamline ? tStart : (t + C4 * h);
    sampleVelocity(
      x + h * (A41 * k1x + A42 * k2x + A43 * k3x),
      y + h * (A41 * k1y + A42 * k2y + A43 * k3y),
      tEval4, K_BUF_PTR, 6
    );

    const k4x = kAt(6), k4y = kAt(7);
    const tEval5 = isStreamline ? tStart : (t + C5 * h);
    sampleVelocity(
      x + h * (A51 * k1x + A52 * k2x + A53 * k3x + A54 * k4x),
      y + h * (A51 * k1y + A52 * k2y + A53 * k3y + A54 * k4y),
      tEval5, K_BUF_PTR, 8
    );

    const k5x = kAt(8), k5y = kAt(9);
    const tEval6 = isStreamline ? tStart : (t + h);
    sampleVelocity(
      x + h * (A61 * k1x + A62 * k2x + A63 * k3x + A64 * k4x + A65 * k5x),
      y + h * (A61 * k1y + A62 * k2y + A63 * k3y + A64 * k4y + A65 * k5y),
      tEval6, K_BUF_PTR, 10
    );

    const k6x = kAt(10), k6y = kAt(11);
    const xNext = x + h * (B1 * k1x + B3 * k3x + B4 * k4x + B5 * k5x + B6 * k6x);
    const yNext = y + h * (B1 * k1y + B3 * k3y + B4 * k4y + B5 * k5y + B6 * k6y);

    sampleVelocity(xNext, yNext, tEval6, K_BUF_PTR, 12);
    const k7x = kAt(12), k7y = kAt(13);

    const errX = h * (E1 * k1x + E3 * k3x + E4 * k4x + E5 * k5x + E6 * k6x + E7 * k7x);
    const errY = h * (E1 * k1y + E3 * k3y + E4 * k4y + E5 * k5y + E6 * k6y + E7 * k7y);
    const err = Math.sqrt(0.5 * (errX * errX + errY * errY));

    if (err <= tol || Math.abs(h) <= hMin * 1.01) {
      const dx = xNext - x;
      const dy = yNext - y;
      arcLen += Math.sqrt(dx * dx + dy * dy);
      x = xNext;
      y = yNext;
      t += h;
      setK(0, k7x);
      setK(1, k7y);
      steps++;
    }

    const ratio = err > 1e-15 ? tol / err : 10.0;
    let scale = 0.9 * Math.pow(ratio, 0.2);
    if (scale < 0.25) scale = 0.25;
    if (scale > 2.5) scale = 2.5;
    let nextMag = Math.abs(h) * scale;
    if (nextMag < hMin) nextMag = hMin;
    if (nextMag > hMax) nextMag = hMax;
    h = nextMag * dir;
  }

  store<f64>(outPtr, x);
  store<f64>(outPtr + 8, y);
  store<f64>(outPtr + 16, arcLen);
  store<f64>(outPtr + 24, <f64>steps);
}
