import "./abort";
import {
  vpinReset,
  vpinProcessBar,
  getAlerts,
  getSevereAlerts,
  getMaxVpin,
  getFilledBuckets,
} from "./vpin";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = (h ^ v) * 0x9E3779B97F4A7C15;
  x ^= x >> 30;
  x *= 0xBF58476D1CE4E5B9;
  x ^= x >> 27;
  return x ^ (x >> 31);
}

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // Simulate 4 trading sessions with calm balanced flow followed by toxic informed sweeps
  for (let session: i32 = 0; session < 4; session++) {
    const basePrice: f32 = 4200.0 + <f32>session * 125.0;
    const bucketSize: f32 = 2500.0 + <f32>session * 500.0;
    vpinReset(bucketSize, basePrice);

    let price: f32 = basePrice;
    let rng: u64 = 0x5650494E32303236 ^ (<u64>session * 0x9E3779B97F4A7C15);

    for (let t: i32 = 0; t < 1800; t++) {
      rng = mix64(rng, <u64>t);
      const u = <f32>(<u32>(rng & 0xFFFF)) / <f32>65536.0 - <f32>0.5;

      // Inject informed order-flow toxicity burst in bars [650..920] and [1300..1500]
      let drift: f32 = 0.0;
      let volMult: f32 = 1.0;
      if (t >= 650 && t < 920) {
        drift = session % 2 == 0 ? <f32>0.38 : <f32>-0.42;
        volMult = 2.8;
      } else if (t >= 1300 && t < 1500) {
        drift = <f32>-0.52;
        volMult = 3.4;
      }

      price += drift + u * <f32>0.45;
      const rawVol: f32 = (<f32>280.0 + <f32>(<u32>((rng >> 16) & 0x3FF)) * <f32>1.1) * volMult;
      const vpin = vpinProcessBar(price, rawVol);

      if ((t & 31) == 31) {
        const bps = <u32>Mathf.trunc(vpin * <f32>10000.0);
        checksum = mix64(checksum, <u64>bps);
      }
    }

    const maxBps = <u32>Mathf.trunc(getMaxVpin() * <f32>10000.0);
    checksum = mix64(checksum, <u64>getAlerts());
    checksum = mix64(checksum, <u64>getSevereAlerts());
    checksum = mix64(checksum, <u64>getFilledBuckets());
    checksum = mix64(checksum, <u64>maxBps);
  }

  return checksum;
}
