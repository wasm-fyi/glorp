import {
  GateOp,
  OP_U1,
  OP_U2,
  OP_CNOT,
  OP_CZ,
  OP_CPHASE,
  OP_SWAP,
} from "./gates";

// Place dense statevector at 1 MiB offset, growing linear memory cleanly on demand.
export const STATE_BASE_PTR: usize = 1 << 20;

export function ensureStatevectorMemory(nQubits: i32): void {
  const bytesNeeded: usize = (<usize>1 << nQubits) << 3;
  const totalBytes: usize = STATE_BASE_PTR + bytesNeeded;
  const pagesNeeded: i32 = <i32>((totalBytes + 65535) >> 16);
  const curPages = memory.size();
  if (curPages < pagesNeeded) {
    memory.grow(pagesNeeded - curPages);
  }
}

export function resetStateZero(nQubits: i32): void {
  ensureStatevectorMemory(nQubits);
  const bytesNeeded: usize = (<usize>1 << nQubits) << 3;
  memory.fill(STATE_BASE_PTR, 0, bytesNeeded);
  store<f32>(STATE_BASE_PTR, 1.0);
}

/**
 * Applies a single-qubit 2x2 unitary matrix `m` to qubit `q`.
 * For stride >= 2 (q >= 1), processes 2 complex amplitudes per v128 vector
 * using Wasm 3.0 `f32x4.relaxed_madd`.
 */
export function applySingleQubitU(
  nQubits: i32,
  q: i32,
  m: StaticArray<f32>
): void {
  const nStates: usize = <usize>1 << nQubits;
  const stride: usize = <usize>1 << q;
  const step: usize = stride << 1;

  const u00r = m[0]; const u00i = m[1];
  const u01r = m[2]; const u01i = m[3];
  const u10r = m[4]; const u10i = m[5];
  const u11r = m[6]; const u11i = m[7];

  if (stride >= 2) {
    // Pack complex scalars for 2-wide complex SIMD multiplication:
    // (a_re, a_im) * (u_re, u_im) = a_re*[u_re, u_im] + a_im*[-u_im, u_re]
    const vU00   = f32x4(u00r, u00i, u00r, u00i);
    const vU00sw = f32x4(-u00i, u00r, -u00i, u00r);
    const vU01   = f32x4(u01r, u01i, u01r, u01i);
    const vU01sw = f32x4(-u01i, u01r, -u01i, u01r);

    const vU10   = f32x4(u10r, u10i, u10r, u10i);
    const vU10sw = f32x4(-u10i, u10r, -u10i, u10r);
    const vU11   = f32x4(u11r, u11i, u11r, u11i);
    const vU11sw = f32x4(-u11i, u11r, -u11i, u11r);

    for (let base: usize = 0; base < nStates; base += step) {
      for (let k: usize = 0; k < stride; k += 2) {
        const p0 = STATE_BASE_PTR + ((base + k) << 3);
        const p1 = STATE_BASE_PTR + ((base + k + stride) << 3);

        const a0 = v128.load(p0);
        const a1 = v128.load(p1);

        const a0_re = i32x4.shuffle(a0, a0, 0, 0, 2, 2);
        const a0_im = i32x4.shuffle(a0, a0, 1, 1, 3, 3);
        const a1_re = i32x4.shuffle(a1, a1, 0, 0, 2, 2);
        const a1_im = i32x4.shuffle(a1, a1, 1, 1, 3, 3);

        let r0 = f32x4.mul(a0_re, vU00);
        r0 = f32x4.relaxed_madd(a0_im, vU00sw, r0);
        r0 = f32x4.relaxed_madd(a1_re, vU01, r0);
        r0 = f32x4.relaxed_madd(a1_im, vU01sw, r0);

        let r1 = f32x4.mul(a0_re, vU10);
        r1 = f32x4.relaxed_madd(a0_im, vU10sw, r1);
        r1 = f32x4.relaxed_madd(a1_re, vU11, r1);
        r1 = f32x4.relaxed_madd(a1_im, vU11sw, r1);

        v128.store(p0, r0);
        v128.store(p1, r1);
      }
    }
    return;
  }

  // stride == 1 (q == 0): adjacent amplitudes in one 128-bit load
  for (let base: usize = 0; base < nStates; base += 2) {
    const p0 = STATE_BASE_PTR + (base << 3);
    const p1 = p0 + 8;
    const a0r = load<f32>(p0);
    const a0i = load<f32>(p0 + 4);
    const a1r = load<f32>(p1);
    const a1i = load<f32>(p1 + 4);

    const n0r = (u00r * a0r - u00i * a0i) + (u01r * a1r - u01i * a1i);
    const n0i = (u00r * a0i + u00i * a0r) + (u01r * a1i + u01i * a1r);
    const n1r = (u10r * a0r - u10i * a0i) + (u11r * a1r - u11i * a1i);
    const n1i = (u10r * a0i + u10i * a0r) + (u11r * a1i + u11i * a1r);

    store<f32>(p0, n0r);
    store<f32>(p0 + 4, n0i);
    store<f32>(p1, n1r);
    store<f32>(p1 + 4, n1i);
  }
}

/**
 * Applies a fused 2-qubit 4x4 complex unitary matrix to (qLo < qHi) in a single pass.
 */
export function applyTwoQubitU(
  nQubits: i32,
  qLo: i32,
  qHi: i32,
  m: StaticArray<f32>
): void {
  const nQuarter: usize = <usize>1 << (nQubits - 2);
  const sLo: usize = <usize>1 << qLo;
  const sHi: usize = <usize>1 << qHi;
  const maskLo: usize = sLo - 1;
  const maskHi: usize = sHi - 1;

  for (let idx: usize = 0; idx < nQuarter; idx++) {
    // Insert 0 bit at qLo and 0 bit at qHi
    const low = idx & maskLo;
    const tmp = ((idx ^ low) << 1) | low;
    const mid = tmp & maskHi;
    const i00 = ((tmp ^ mid) << 1) | mid;

    const p0 = STATE_BASE_PTR + (i00 << 3);
    const p1 = STATE_BASE_PTR + ((i00 | sLo) << 3);
    const p2 = STATE_BASE_PTR + ((i00 | sHi) << 3);
    const p3 = STATE_BASE_PTR + ((i00 | sLo | sHi) << 3);

    const a0r = load<f32>(p0); const a0i = load<f32>(p0 + 4);
    const a1r = load<f32>(p1); const a1i = load<f32>(p1 + 4);
    const a2r = load<f32>(p2); const a2i = load<f32>(p2 + 4);
    const a3r = load<f32>(p3); const a3i = load<f32>(p3 + 4);

    // 4-element complex matvec unrolled for speed
    const out0r = (m[0] * a0r - m[1] * a0i) + (m[2] * a1r - m[3] * a1i) + (m[4] * a2r - m[5] * a2i) + (m[6] * a3r - m[7] * a3i);
    const out0i = (m[0] * a0i + m[1] * a0r) + (m[2] * a1i + m[3] * a1r) + (m[4] * a2i + m[5] * a2r) + (m[6] * a3i + m[7] * a3r);

    const out1r = (m[8] * a0r - m[9] * a0i) + (m[10] * a1r - m[11] * a1i) + (m[12] * a2r - m[13] * a2i) + (m[14] * a3r - m[15] * a3i);
    const out1i = (m[8] * a0i + m[9] * a0r) + (m[10] * a1i + m[11] * a1r) + (m[12] * a2i + m[13] * a2r) + (m[14] * a3i + m[15] * a3r);

    const out2r = (m[16] * a0r - m[17] * a0i) + (m[18] * a1r - m[19] * a1i) + (m[20] * a2r - m[21] * a2i) + (m[22] * a3r - m[23] * a3i);
    const out2i = (m[16] * a0i + m[17] * a0r) + (m[18] * a1i + m[19] * a1r) + (m[20] * a2i + m[21] * a2r) + (m[22] * a3i + m[23] * a3r);

    const out3r = (m[24] * a0r - m[25] * a0i) + (m[26] * a1r - m[27] * a1i) + (m[28] * a2r - m[29] * a2i) + (m[30] * a3r - m[31] * a3i);
    const out3i = (m[24] * a0i + m[25] * a0r) + (m[26] * a1i + m[27] * a1r) + (m[28] * a2i + m[29] * a2r) + (m[30] * a3i + m[31] * a3r);

    store<f32>(p0, out0r); store<f32>(p0 + 4, out0i);
    store<f32>(p1, out1r); store<f32>(p1 + 4, out1i);
    store<f32>(p2, out2r); store<f32>(p2 + 4, out2i);
    store<f32>(p3, out3r); store<f32>(p3 + 4, out3i);
  }
}

export function applyCNOT(nQubits: i32, ctrl: i32, targ: i32): void {
  const nQuarter: usize = <usize>1 << (nQubits - 2);
  const qLo = ctrl < targ ? ctrl : targ;
  const qHi = ctrl < targ ? targ : ctrl;
  const sLo: usize = <usize>1 << qLo;
  const sHi: usize = <usize>1 << qHi;
  const sCtrl: usize = <usize>1 << ctrl;
  const sTarg: usize = <usize>1 << targ;
  const maskLo: usize = sLo - 1;
  const maskHi: usize = sHi - 1;

  for (let idx: usize = 0; idx < nQuarter; idx++) {
    const low = idx & maskLo;
    const tmp = ((idx ^ low) << 1) | low;
    const mid = tmp & maskHi;
    const i00 = ((tmp ^ mid) << 1) | mid;

    const pA = STATE_BASE_PTR + ((i00 | sCtrl) << 3);
    const pB = STATE_BASE_PTR + ((i00 | sCtrl | sTarg) << 3);
    const vA = load<u64>(pA);
    const vB = load<u64>(pB);
    store<u64>(pA, vB);
    store<u64>(pB, vA);
  }
}

export function applyCPhase(nQubits: i32, q0: i32, q1: i32, angle: f32): void {
  const nQuarter: usize = <usize>1 << (nQubits - 2);
  const qLo = q0 < q1 ? q0 : q1;
  const qHi = q0 < q1 ? q1 : q0;
  const sLo: usize = <usize>1 << qLo;
  const sHi: usize = <usize>1 << qHi;
  const maskLo: usize = sLo - 1;
  const maskHi: usize = sHi - 1;
  const c = Mathf.cos(angle);
  const s = Mathf.sin(angle);

  for (let idx: usize = 0; idx < nQuarter; idx++) {
    const low = idx & maskLo;
    const tmp = ((idx ^ low) << 1) | low;
    const mid = tmp & maskHi;
    const i11 = (((tmp ^ mid) << 1) | mid) | sLo | sHi;
    const p = STATE_BASE_PTR + (i11 << 3);
    const ar = load<f32>(p);
    const ai = load<f32>(p + 4);
    store<f32>(p, c * ar - s * ai);
    store<f32>(p + 4, c * ai + s * ar);
  }
}

export function applySWAP(nQubits: i32, q0: i32, q1: i32): void {
  const nQuarter: usize = <usize>1 << (nQubits - 2);
  const qLo = q0 < q1 ? q0 : q1;
  const qHi = q0 < q1 ? q1 : q0;
  const sLo: usize = <usize>1 << qLo;
  const sHi: usize = <usize>1 << qHi;
  const maskLo: usize = sLo - 1;
  const maskHi: usize = sHi - 1;

  for (let idx: usize = 0; idx < nQuarter; idx++) {
    const low = idx & maskLo;
    const tmp = ((idx ^ low) << 1) | low;
    const mid = tmp & maskHi;
    const i00 = ((tmp ^ mid) << 1) | mid;

    const pA = STATE_BASE_PTR + ((i00 | sLo) << 3);
    const pB = STATE_BASE_PTR + ((i00 | sHi) << 3);
    const vA = load<u64>(pA);
    const vB = load<u64>(pB);
    store<u64>(pA, vB);
    store<u64>(pB, vA);
  }
}

export function executeCircuit(nQubits: i32, ops: Array<GateOp>): void {
  for (let i = 0; i < ops.length; i++) {
    const op = ops[i];
    if (op.kind == OP_U1) {
      applySingleQubitU(nQubits, op.q0, op.mat);
    } else if (op.kind == OP_U2) {
      applyTwoQubitU(nQubits, op.q0, op.q1, op.mat);
    } else if (op.kind == OP_CNOT) {
      applyCNOT(nQubits, op.q0, op.q1);
    } else if (op.kind == OP_CZ) {
      applyCPhase(nQubits, op.q0, op.q1, <f32>3.141592653589793);
    } else if (op.kind == OP_CPHASE) {
      applyCPhase(nQubits, op.q0, op.q1, op.angle);
    } else if (op.kind == OP_SWAP) {
      applySWAP(nQubits, op.q0, op.q1);
    }
  }
}

/** Computes total probability norm sum |a_i|^2 using relaxed-simd f32x4.relaxed_madd. */
export function computeStateNorm(nQubits: i32): f32 {
  const nFloats: usize = <usize>1 << (nQubits + 1);
  let acc = f32x4.splat(0.0);
  for (let i: usize = 0; i < nFloats; i += 4) {
    const v = v128.load(STATE_BASE_PTR + (i << 2));
    acc = f32x4.relaxed_madd(v, v, acc);
  }
  return (
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3)
  );
}

/** Measures <Z_q> expectation value in a single pass. */
export function expectZ(nQubits: i32, q: i32): f32 {
  const nStates: usize = <usize>1 << nQubits;
  const stride: usize = <usize>1 << q;
  const step: usize = stride << 1;
  let expVal: f64 = 0.0;
  for (let base: usize = 0; base < nStates; base += step) {
    for (let k: usize = 0; k < stride; k++) {
      const p0 = STATE_BASE_PTR + ((base + k) << 3);
      const p1 = STATE_BASE_PTR + ((base + k + stride) << 3);
      const r0 = <f64>load<f32>(p0);
      const i0 = <f64>load<f32>(p0 + 4);
      const r1 = <f64>load<f32>(p1);
      const i1 = <f64>load<f32>(p1 + 4);
      expVal += (r0 * r0 + i0 * i0) - (r1 * r1 + i1 * i1);
    }
  }
  return <f32>expVal;
}
