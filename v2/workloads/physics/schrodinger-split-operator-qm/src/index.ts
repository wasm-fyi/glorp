import "./abort";
import { GRID_BYTES, N } from "./fft2d";
import {
  buildKineticOperator,
  buildPotentialOperatorFromV,
  fillBarrierPotential,
  fillDoubleSlitPotential,
  fillHarmonicBumpPotential,
  initGaussianWavepacket,
} from "./potentials";
import {
  checkUnitaryNorm,
  hashWavefunction,
  regionProbability,
  stepSplitOperator,
} from "./split_step";

// Static linear-memory grid buffers -> 0 allocations, 0 host imports, 100% idempotent
const GRID_DATA_BYTES: i32 = <i32>GRID_BYTES;
const PSI_RE: usize = memory.data(GRID_DATA_BYTES);
const PSI_IM: usize = memory.data(GRID_DATA_BYTES);
const BAK_RE: usize = memory.data(GRID_DATA_BYTES);
const POT_V: usize = memory.data(GRID_DATA_BYTES);
const OP_V_RE: usize = memory.data(GRID_DATA_BYTES);
const OP_V_IM: usize = memory.data(GRID_DATA_BYTES);
const OP_K_RE: usize = memory.data(GRID_DATA_BYTES);
const OP_K_IM: usize = memory.data(GRID_DATA_BYTES);

export function benchmark(): u64 {
  let h: u64 = 0x514D53504C495432; // "QMSPLIT2"
  const dx: f32 = 0.25;
  const dt: f32 = 0.035;
  const mass: f32 = 1.0;

  buildKineticOperator(OP_K_RE, OP_K_IM, dx, dt, mass);

  // Scene 1: 2D Quantum Tunneling through finite rectangular barrier
  // E_k ~ 0.5 * kx^2 = 0.5 * 9 = 4.5; Barrier V0 = 5.2 (classically forbidden -> quantum tunneling!)
  initGaussianWavepacket(PSI_RE, PSI_IM, dx, -3.5, 0.0, 1.35, 3.0, 0.0);
  memory.copy(BAK_RE, PSI_RE, GRID_BYTES); // exercise bulk-memory copy
  fillBarrierPotential(POT_V, dx, -0.35, 0.35, 5.2);
  buildPotentialOperatorFromV(POT_V, OP_V_RE, OP_V_IM, 0.5 * dt);
  stepSplitOperator(PSI_RE, PSI_IM, OP_V_RE, OP_V_IM, OP_K_RE, OP_K_IM, 42);

  if (!checkUnitaryNorm(PSI_RE, PSI_IM)) return 0xDEAD1001;
  const pReflected = regionProbability(PSI_RE, PSI_IM, 0, N >> 1);
  const pTransmitted = regionProbability(PSI_RE, PSI_IM, N >> 1, N);
  if (pTransmitted < 0.02 || pReflected < 0.05) return 0xDEAD1002;
  h = hashWavefunction(PSI_RE, PSI_IM, h);

  // Scene 2: Young's double-slit quantum interference wavepacket diffraction
  initGaussianWavepacket(PSI_RE, PSI_IM, dx, -3.8, 0.0, 2.1, 3.2, 0.0);
  fillDoubleSlitPotential(POT_V, dx, -0.35, 0.35, 1.5, 0.55, 28.0);
  buildPotentialOperatorFromV(POT_V, OP_V_RE, OP_V_IM, 0.5 * dt);
  stepSplitOperator(PSI_RE, PSI_IM, OP_V_RE, OP_V_IM, OP_K_RE, OP_K_IM, 46);

  if (!checkUnitaryNorm(PSI_RE, PSI_IM)) return 0xDEAD2001;
  const pSlitTrans = regionProbability(PSI_RE, PSI_IM, N >> 1, N);
  if (pSlitTrans < 0.02) return 0xDEAD2002;
  h = hashWavefunction(PSI_RE, PSI_IM, h);

  // Scene 3: 2D Anisotropic Harmonic Oscillator + central barrier scattering
  initGaussianWavepacket(PSI_RE, PSI_IM, dx, -2.5, 1.4, 1.1, 1.5, -0.8);
  fillHarmonicBumpPotential(POT_V, dx, 0.45, 0.65, 6.0, 0.9);
  buildPotentialOperatorFromV(POT_V, OP_V_RE, OP_V_IM, 0.5 * dt);
  stepSplitOperator(PSI_RE, PSI_IM, OP_V_RE, OP_V_IM, OP_K_RE, OP_K_IM, 40);

  if (!checkUnitaryNorm(PSI_RE, PSI_IM)) return 0xDEAD3001;
  h = hashWavefunction(PSI_RE, PSI_IM, h);

  return h;
}
