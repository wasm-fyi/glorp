import "./abort";
import { initTables } from "./tables";
import {
  resetModelState,
  synthesizeTestSignal,
  runPsychoacousticModel,
} from "./psy_model";

/**
 * Pure, idempotent ISO 11172-3 MPEG-1 Layer III Psychoacoustic Model II benchmark.
 * Computes 1024-pt FFT polar predictability, 63-band Bark spreading convolution via
 * Wasm 3.0 relaxed-SIMD, pre-echo clamping, per-band Signal-to-Mask Ratios (SMR),
 * and greedy MNR bit allocation via Wasm 3.0 tail-call recursion.
 */
export function benchmark(): u64 {
  resetModelState();
  initTables();
  synthesizeTestSignal();
  return runPsychoacousticModel();
}
