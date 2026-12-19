import "./abort";
import { runVqe20Qubit, runQftRoundtrip14Q, runGroverSearch12Q } from "./circuits";
import { STATE_BASE_PTR } from "./kernels";

function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function quantF64(x: f64, scale: f64): u64 {
  const v = x * scale;
  const q: i64 = <i64>(v >= 0.0 ? v + 0.5 : v - 0.5);
  return <u64>q;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. 20-qubit Hardware-Efficient VQE circuit (1,048,576 complex amplitudes)
  const vqeZ = runVqe20Qubit();
  if (vqeZ < -1000.0) {
    return 0xDEAD0001;
  }
  h = fnv64(h, quantF64(vqeZ, 10000.0));
  // Sample deterministic amplitudes across the 2^20 statevector
  for (let i: usize = 0; i < (1 << 20); i += 16384) {
    const p = STATE_BASE_PTR + (i << 3);
    const re = <f64>load<f32>(p);
    const im = <f64>load<f32>(p + 4);
    h = fnv64(h, quantF64(re, 100000.0));
    h = fnv64(h, quantF64(im, 100000.0));
  }

  // 2. 14-qubit QFT + Inverse QFT round-trip
  const qftRes = runQftRoundtrip14Q(0x2B57);
  if (qftRes < -1000.0) {
    return 0xDEAD0002;
  }
  h = fnv64(h, quantF64(qftRes, 100000.0));

  // 3. 12-qubit Grover search (50 amplitude amplification iterations)
  const groverProb = runGroverSearch12Q(0xA73);
  if (groverProb < -1000.0) {
    return 0xDEAD0003;
  }
  h = fnv64(h, quantF64(groverProb, 100000.0));

  return h;
}
