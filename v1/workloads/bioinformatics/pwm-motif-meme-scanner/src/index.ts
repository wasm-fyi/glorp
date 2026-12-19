import { buildAllPwms } from "./pwm";
import { scanPromoters } from "./scanner";

export function benchmark(): u64 {
  // Build 4xW log-odds matrices and compute exact null-distribution thresholds at p <= 2.5e-4
  let h = buildAllPwms(0.00025);
  h ^= scanPromoters();
  h *= 1099511628211;
  return h;
}
