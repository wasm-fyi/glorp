import {
  PROJ_OUT_PTR,
  buildTestTrack,
  getPathTheta,
  getPathX,
  getPathY,
} from "./path";
import {
  VEH_STATE_PTR,
  clampF64,
  resetVehicle,
  stanleySteer,
  stepStanleyVehicle,
} from "./stanley";

const DT: f64 = 0.02;
const STEPS: i32 = 1400;

@inline
function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

@inline
function quantize(x: f64): u64 {
  const c = clampF64(x, -500.0, 500.0);
  return <u64>(<i64>(c * 65536.0));
}

function verifyStanleyLaw(): bool {
  // Heading aligned (thetaP = 0, yaw = 0), front axle 2.0m to the right of path (cte = +2.0), v = 10 m/s
  // With k=2.5, k_soft=1.0 -> atan2(5.0, 11.0) > 0 (steers left back onto path)
  const dRight = stanleySteer(0.0, 0.0, 2.0, 10.0, 0.0, 0.0, 0.0, 2.5, 1.0, 0.0, 0.0, 0.6);
  const dLeft = stanleySteer(0.0, 0.0, -2.0, 10.0, 0.0, 0.0, 0.0, 2.5, 1.0, 0.0, 0.0, 0.6);
  if (dRight <= 0.4 || dLeft >= -0.4) return false;
  if (Math.abs(dRight + dLeft) > 1e-9) return false;

  // High speed attenuation: at v=30 m/s, cross-track gain angle must be smaller than at v=5 m/s
  const dLowV = stanleySteer(0.0, 0.0, 1.0, 5.0, 0.0, 0.0, 0.0, 2.5, 1.0, 0.0, 0.0, 0.6);
  const dHighV = stanleySteer(0.0, 0.0, 1.0, 30.0, 0.0, 0.0, 0.0, 2.5, 1.0, 0.0, 0.0, 0.6);
  if (dHighV >= dLowV) return false;
  return true;
}

export function benchmark(): u64 {
  if (!verifyStanleyLaw()) {
    return 0xDEAD000600000001;
  }

  buildTestTrack();

  let h: u64 = 0xcbf29ce484222325;

  // Three speed regimes: urban (7 m/s), arterial (15 m/s), highway (24 m/s)
  for (let regime: i32 = 0; regime < 3; regime++) {
    const speed: f64 = regime == 0 ? 7.0 : (regime == 1 ? 15.0 : 24.0);
    const kGain: f64 = regime == 0 ? 2.4 : (regime == 1 ? 2.8 : 3.2);
    const kSoft: f64 = 1.2;

    const startIdx: i32 = (regime * 40) % 160;
    const x0 = getPathX(startIdx) - 0.6;
    const y0 = getPathY(startIdx) + 0.8;
    const yaw0 = getPathTheta(startIdx) - 0.12;
    resetVehicle(x0, y0, yaw0);

    let hint: i32 = startIdx;
    let rmsCteAcc: f64 = 0.0;
    let maxSteerSeen: f64 = 0.0;

    for (let step: i32 = 0; step < STEPS; step++) {
      hint = stepStanleyVehicle(hint, speed, DT, kGain, kSoft);

      const cte = load<f64>(PROJ_OUT_PTR + 8);
      const steer = load<f64>(VEH_STATE_PTR + 40);
      if (step > 100) {
        rmsCteAcc += cte * cte;
      }
      const absSteer = Math.abs(steer);
      if (absSteer > maxSteerSeen) maxSteerSeen = absSteer;

      if ((step & 7) == 0) {
        h = mix64(h, quantize(load<f64>(VEH_STATE_PTR + 0)));
        h = mix64(h, quantize(load<f64>(VEH_STATE_PTR + 8)));
        h = mix64(h, quantize(load<f64>(VEH_STATE_PTR + 16)));
        h = mix64(h, quantize(steer));
        h = mix64(h, quantize(cte));
      }
    }

    const rmsCte = Math.sqrt(rmsCteAcc / <f64>(STEPS - 100));
    if (rmsCte > 2.5) {
      return 0xDEAD000600000002 | <u64>regime;
    }
    h = mix64(h, quantize(rmsCte));
    h = mix64(h, quantize(maxSteerSeen));
  }

  return h;
}
