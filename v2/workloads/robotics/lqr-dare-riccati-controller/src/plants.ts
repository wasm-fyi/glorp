import { MAT_BYTES, matSet, matZero } from "./linalg_simd";
import { discretizePlantZOH } from "./dare_sda";

export const AC_BUF: usize = memory.data(MAT_BYTES);
export const BC_BUF: usize = memory.data(MAT_BYTES);

// Builds 6-state double-inverted-pendulum on a cart: [x, xd, th1, th1d, th2, th2d], 1 input F
export function buildDoublePendulumPlant(
  Ad: usize,
  Bd: usize,
  Q: usize,
  R: usize,
  gravScale: f64
): void {
  matZero(AC_BUF);
  matZero(BC_BUF);
  matZero(Q);
  matZero(R);

  const g: f64 = 9.81 * gravScale;
  // Linearized coupled cart + lower & upper pendulum dynamics
  matSet(AC_BUF, 0, 1, 1.0);
  matSet(AC_BUF, 1, 1, -0.15);
  matSet(AC_BUF, 1, 2, -2.45 * gravScale);
  matSet(AC_BUF, 1, 4, 0.35 * gravScale);

  matSet(AC_BUF, 2, 3, 1.0);
  matSet(AC_BUF, 3, 1, 0.30);
  matSet(AC_BUF, 3, 2, 2.2 * g);
  matSet(AC_BUF, 3, 3, -0.04);
  matSet(AC_BUF, 3, 4, -0.75 * g);

  matSet(AC_BUF, 4, 5, 1.0);
  matSet(AC_BUF, 5, 2, -0.95 * g);
  matSet(AC_BUF, 5, 4, 1.65 * g);
  matSet(AC_BUF, 5, 5, -0.03);

  matSet(BC_BUF, 1, 0, 0.85);
  matSet(BC_BUF, 3, 0, -1.65);
  matSet(BC_BUF, 5, 0, 0.72);

  discretizePlantZOH(AC_BUF, BC_BUF, Ad, Bd, 6, 1, 0.02);

  matSet(Q, 0, 0, 12.0);
  matSet(Q, 1, 1, 2.5);
  matSet(Q, 2, 2, 48.0);
  matSet(Q, 3, 3, 4.0);
  matSet(Q, 4, 4, 65.0);
  matSet(Q, 5, 5, 5.0);
  matSet(R, 0, 0, 0.15);
}

// Builds 8-state full-car active suspension: [zs, zsd, pitch, pitchd, roll, rolld, zu_f, zu_r], 4 inputs
export function buildActiveSuspensionPlant(
  Ad: usize,
  Bd: usize,
  Q: usize,
  R: usize,
  speedScale: f64
): void {
  matZero(AC_BUF);
  matZero(BC_BUF);
  matZero(Q);
  matZero(R);

  const ks: f64 = 24.0 * speedScale;
  const cs: f64 = 2.8;
  const kt: f64 = 160.0;

  // Sprung heave, pitch, roll + front/rear unsprung wheel deflections
  matSet(AC_BUF, 0, 1, 1.0);
  matSet(AC_BUF, 1, 0, -2.0 * ks);
  matSet(AC_BUF, 1, 1, -2.0 * cs);
  matSet(AC_BUF, 1, 6, ks);
  matSet(AC_BUF, 1, 7, ks);

  matSet(AC_BUF, 2, 3, 1.0);
  matSet(AC_BUF, 3, 2, -2.6 * ks);
  matSet(AC_BUF, 3, 3, -2.6 * cs);
  matSet(AC_BUF, 3, 6, 1.2 * ks);
  matSet(AC_BUF, 3, 7, -1.2 * ks);

  matSet(AC_BUF, 4, 5, 1.0);
  matSet(AC_BUF, 5, 4, -3.1 * ks);
  matSet(AC_BUF, 5, 5, -3.2 * cs);

  matSet(AC_BUF, 6, 0, 6.0 * ks);
  matSet(AC_BUF, 6, 2, 6.0 * ks);
  matSet(AC_BUF, 6, 6, -6.0 * (ks + kt) * 0.08);
  matSet(AC_BUF, 6, 7, 0.5);

  matSet(AC_BUF, 7, 0, 6.0 * ks);
  matSet(AC_BUF, 7, 2, -6.0 * ks);
  matSet(AC_BUF, 7, 6, 0.5);
  matSet(AC_BUF, 7, 7, -6.0 * (ks + kt) * 0.08);

  // 4 active suspension actuators (FL, FR, RL, RR)
  matSet(BC_BUF, 1, 0, 0.25); matSet(BC_BUF, 1, 1, 0.25);
  matSet(BC_BUF, 1, 2, 0.25); matSet(BC_BUF, 1, 3, 0.25);
  matSet(BC_BUF, 3, 0, 0.40); matSet(BC_BUF, 3, 1, 0.40);
  matSet(BC_BUF, 3, 2, -0.40); matSet(BC_BUF, 3, 3, -0.40);
  matSet(BC_BUF, 5, 0, 0.55); matSet(BC_BUF, 5, 1, -0.55);
  matSet(BC_BUF, 5, 2, 0.55); matSet(BC_BUF, 5, 3, -0.55);
  matSet(BC_BUF, 6, 0, -0.80); matSet(BC_BUF, 6, 1, -0.80);
  matSet(BC_BUF, 7, 2, -0.80); matSet(BC_BUF, 7, 3, -0.80);

  discretizePlantZOH(AC_BUF, BC_BUF, Ad, Bd, 8, 4, 0.01);

  matSet(Q, 0, 0, 140.0);
  matSet(Q, 1, 1, 18.0);
  matSet(Q, 2, 2, 180.0);
  matSet(Q, 3, 3, 22.0);
  matSet(Q, 4, 4, 160.0);
  matSet(Q, 5, 5, 20.0);
  matSet(Q, 6, 6, 35.0);
  matSet(Q, 7, 7, 35.0);

  for (let i: i32 = 0; i < 4; i++) {
    matSet(R, i, i, 0.08);
  }
}
