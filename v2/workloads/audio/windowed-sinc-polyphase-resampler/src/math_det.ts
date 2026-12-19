export const PI_D: f64 = 3.14159265358979323846;
export const TWO_PI_D: f64 = 6.28318530717958647692;

@inline
export function fabsD(x: f64): f64 {
  return x < 0.0 ? -x : x;
}

export function sinD(xIn: f64): f64 {
  let x = xIn;
  const k = <i64>(x / TWO_PI_D);
  x -= <f64>k * TWO_PI_D;
  if (x > PI_D) x -= TWO_PI_D;
  if (x < -PI_D) x += TWO_PI_D;
  if (x > PI_D * 0.5) {
    x = PI_D - x;
  } else if (x < -PI_D * 0.5) {
    x = -PI_D - x;
  }
  const x2 = x * x;
  let term = x;
  let sum = x;
  for (let i = 1; i <= 9; i++) {
    term *= -x2 / <f64>((2 * i) * (2 * i + 1));
    sum += term;
  }
  return sum;
}

@inline
export function cosD(x: f64): f64 {
  return sinD(x + PI_D * 0.5);
}

export function sqrtD(x: f64): f64 {
  if (x <= 0.0) return 0.0;
  let g = x > 1.0 ? x * 0.5 : 1.0;
  for (let i = 0; i < 10; i++) {
    g = 0.5 * (g + x / g);
  }
  return g;
}

export function besselI0(x: f64): f64 {
  const ax = x < 0.0 ? -x : x;
  const half = 0.5 * ax;
  const h2 = half * half;
  let sum = 1.0;
  let term = 1.0;
  for (let k = 1; k <= 22; k++) {
    term *= h2 / <f64>(k * k);
    sum += term;
  }
  return sum;
}
