// Quantum gate representations & 1-qubit / 2-qubit gate fusion optimizer.

export const OP_U1: i32 = 0;
export const OP_U2: i32 = 1;
export const OP_CNOT: i32 = 2;
export const OP_CZ: i32 = 3;
export const OP_CPHASE: i32 = 4;
export const OP_SWAP: i32 = 5;

export class GateOp {
  kind: i32;
  q0: i32;
  q1: i32;
  angle: f32;
  // Flat complex f32 matrix: 8 floats for 2x2 (OP_U1), 32 floats for 4x4 (OP_U2)
  mat: StaticArray<f32>;

  constructor(kind: i32, q0: i32, q1: i32, angle: f32, mat: StaticArray<f32>) {
    this.kind = kind;
    this.q0 = q0;
    this.q1 = q1;
    this.angle = angle;
    this.mat = mat;
  }
}

export function makeIdentity2(): StaticArray<f32> {
  const m = new StaticArray<f32>(8);
  m[0] = 1.0; // (0,0) re
  m[6] = 1.0; // (1,1) re
  return m;
}

export function makeIdentity4(): StaticArray<f32> {
  const m = new StaticArray<f32>(32);
  m[0] = 1.0;  // (0,0)
  m[10] = 1.0; // (1,1)
  m[20] = 1.0; // (2,2)
  m[30] = 1.0; // (3,3)
  return m;
}

export function makeHadamard(): StaticArray<f32> {
  const s: f32 = <f32>0.7071067811865475;
  const m = new StaticArray<f32>(8);
  m[0] = s; m[2] = s;
  m[4] = s; m[6] = -s;
  return m;
}

export function makeX(): StaticArray<f32> {
  const m = new StaticArray<f32>(8);
  m[2] = 1.0;
  m[4] = 1.0;
  return m;
}

export function makeRX(theta: f32): StaticArray<f32> {
  const h = theta * <f32>0.5;
  const c = Mathf.cos(h);
  const s = Mathf.sin(h);
  const m = new StaticArray<f32>(8);
  m[0] = c;  m[3] = -s;
  m[5] = -s; m[6] = c;
  return m;
}

export function makeRY(theta: f32): StaticArray<f32> {
  const h = theta * <f32>0.5;
  const c = Mathf.cos(h);
  const s = Mathf.sin(h);
  const m = new StaticArray<f32>(8);
  m[0] = c; m[2] = -s;
  m[4] = s; m[6] = c;
  return m;
}

export function makeRZ(theta: f32): StaticArray<f32> {
  const h = theta * <f32>0.5;
  const c = Mathf.cos(h);
  const s = Mathf.sin(h);
  const m = new StaticArray<f32>(8);
  m[0] = c; m[1] = -s;
  m[6] = c; m[7] = s;
  return m;
}

export function makePhase(phi: f32): StaticArray<f32> {
  const m = new StaticArray<f32>(8);
  m[0] = 1.0;
  m[6] = Mathf.cos(phi);
  m[7] = Mathf.sin(phi);
  return m;
}

/** C = B * A for 2x2 complex matrices (apply A first, then B). */
export function mulMat2(b: StaticArray<f32>, a: StaticArray<f32>): StaticArray<f32> {
  const c = new StaticArray<f32>(8);
  for (let r: i32 = 0; r < 2; r++) {
    for (let col: i32 = 0; col < 2; col++) {
      let sr: f32 = 0.0;
      let si: f32 = 0.0;
      for (let k: i32 = 0; k < 2; k++) {
        const bi = (r * 2 + k) << 1;
        const ai = (k * 2 + col) << 1;
        const br = b[bi];
        const b_im = b[bi + 1];
        const ar = a[ai];
        const a_im = a[ai + 1];
        sr += br * ar - b_im * a_im;
        si += br * a_im + b_im * ar;
      }
      const ci = (r * 2 + col) << 1;
      c[ci] = sr;
      c[ci + 1] = si;
    }
  }
  return c;
}

/** C = B * A for 4x4 complex matrices (apply A first, then B). */
export function mulMat4(b: StaticArray<f32>, a: StaticArray<f32>): StaticArray<f32> {
  const c = new StaticArray<f32>(32);
  for (let r: i32 = 0; r < 4; r++) {
    for (let col: i32 = 0; col < 4; col++) {
      let sr: f32 = 0.0;
      let si: f32 = 0.0;
      for (let k: i32 = 0; k < 4; k++) {
        const bi = (r * 4 + k) << 1;
        const ai = (k * 4 + col) << 1;
        const br = b[bi];
        const b_im = b[bi + 1];
        const ar = a[ai];
        const a_im = a[ai + 1];
        sr += br * ar - b_im * a_im;
        si += br * a_im + b_im * ar;
      }
      const ci = (r * 4 + col) << 1;
      c[ci] = sr;
      c[ci + 1] = si;
    }
  }
  return c;
}

/**
 * Lifts any GateOp acting within qubit pair (qLo < qHi) into a 4x4 unitary matrix.
 * Basis ordering: bit 0 = qLo, bit 1 = qHi, so idx = (bit(qHi) << 1) | bit(qLo).
 */
export function liftOpTo4x4(op: GateOp, qLo: i32, qHi: i32): StaticArray<f32> {
  const m = new StaticArray<f32>(32);
  if (op.kind == OP_U1) {
    const u = op.mat;
    if (op.q0 == qLo) {
      // I (qHi) kron U (qLo)
      for (let hi: i32 = 0; hi < 2; hi++) {
        const base = hi << 1;
        for (let r: i32 = 0; r < 2; r++) {
          for (let c: i32 = 0; c < 2; c++) {
            const dst = ((base + r) * 4 + (base + c)) << 1;
            const src = (r * 2 + c) << 1;
            m[dst] = u[src];
            m[dst + 1] = u[src + 1];
          }
        }
      }
    } else {
      // U (qHi) kron I (qLo)
      for (let lo: i32 = 0; lo < 2; lo++) {
        for (let r: i32 = 0; r < 2; r++) {
          for (let c: i32 = 0; c < 2; c++) {
            const dst = (((r << 1) | lo) * 4 + ((c << 1) | lo)) << 1;
            const src = (r * 2 + c) << 1;
            m[dst] = u[src];
            m[dst + 1] = u[src + 1];
          }
        }
      }
    }
    return m;
  }

  if (op.kind == OP_CNOT) {
    if (op.q0 == qLo && op.q1 == qHi) {
      // control=bit0, target=bit1: 0->0, 1->3, 2->2, 3->1
      m[0] = 1.0; m[26] = 1.0; m[20] = 1.0; m[14] = 1.0;
    } else {
      // control=bit1, target=bit0: 0->0, 1->1, 2->3, 3->2
      m[0] = 1.0; m[10] = 1.0; m[30] = 1.0; m[22] = 1.0;
    }
    return m;
  }

  if (op.kind == OP_CZ) {
    m[0] = 1.0; m[10] = 1.0; m[20] = 1.0; m[30] = -1.0;
    return m;
  }

  if (op.kind == OP_CPHASE) {
    m[0] = 1.0; m[10] = 1.0; m[20] = 1.0;
    m[30] = Mathf.cos(op.angle);
    m[31] = Mathf.sin(op.angle);
    return m;
  }

  if (op.kind == OP_SWAP) {
    m[0] = 1.0; m[12] = 1.0; m[18] = 1.0; m[30] = 1.0;
    return m;
  }

  return op.mat;
}

/**
 * Fuses consecutive 1-qubit gates on the same qubit, and then fuses adjacent
 * 1-qubit + 2-qubit subcircuits acting on the same qubit pair {qLo, qHi} into
 * single 4x4 OP_U2 unitaries to minimize memory bandwidth passes.
 */
export function fuseCircuit(ops: Array<GateOp>, nQubits: i32): Array<GateOp> {
  // Stage 1: coalesce consecutive 1-qubit gates per wire
  const stage1 = new Array<GateOp>();
  const pending = new StaticArray<StaticArray<f32> | null>(nQubits);

  for (let i = 0; i < ops.length; i++) {
    const op = ops[i];
    if (op.kind == OP_U1) {
      const prev = pending[op.q0];
      pending[op.q0] = prev === null ? op.mat : mulMat2(op.mat, prev);
    } else {
      const p0 = pending[op.q0];
      if (p0 !== null) {
        stage1.push(new GateOp(OP_U1, op.q0, -1, 0.0, p0));
        pending[op.q0] = null;
      }
      if (op.q1 >= 0) {
        const p1 = pending[op.q1];
        if (p1 !== null) {
          stage1.push(new GateOp(OP_U1, op.q1, -1, 0.0, p1));
          pending[op.q1] = null;
        }
      }
      stage1.push(op);
    }
  }
  for (let q: i32 = 0; q < nQubits; q++) {
    const pq = pending[q];
    if (pq !== null) {
      stage1.push(new GateOp(OP_U1, q, -1, 0.0, pq));
    }
  }

  // Stage 2: greedily fuse adjacent gates sharing a 2-qubit window {qLo, qHi}
  const out = new Array<GateOp>();
  let idx: i32 = 0;
  while (idx < stage1.length) {
    const cur = stage1[idx];
    if (cur.kind == OP_U1 || cur.q1 < 0) {
      // Check if next gate is a 2-qubit gate involving cur.q0
      if (idx + 1 < stage1.length) {
        const nxt = stage1[idx + 1];
        if (nxt.q1 >= 0 && (nxt.q0 == cur.q0 || nxt.q1 == cur.q0)) {
          const qLo = nxt.q0 < nxt.q1 ? nxt.q0 : nxt.q1;
          const qHi = nxt.q0 < nxt.q1 ? nxt.q1 : nxt.q0;
          let acc = liftOpTo4x4(cur, qLo, qHi);
          let j = idx + 1;
          while (j < stage1.length) {
            const g = stage1[j];
            const touchesOnlyPair =
              g.q1 < 0
                ? (g.q0 == qLo || g.q0 == qHi)
                : ((g.q0 == qLo && g.q1 == qHi) || (g.q0 == qHi && g.q1 == qLo));
            if (!touchesOnlyPair) break;
            acc = mulMat4(liftOpTo4x4(g, qLo, qHi), acc);
            j++;
          }
          out.push(new GateOp(OP_U2, qLo, qHi, 0.0, acc));
          idx = j;
          continue;
        }
      }
      out.push(cur);
      idx++;
    } else {
      const qLo = cur.q0 < cur.q1 ? cur.q0 : cur.q1;
      const qHi = cur.q0 < cur.q1 ? cur.q1 : cur.q0;
      let j = idx + 1;
      let count: i32 = 1;
      while (j < stage1.length) {
        const g = stage1[j];
        const touchesOnlyPair =
          g.q1 < 0
            ? (g.q0 == qLo || g.q0 == qHi)
            : ((g.q0 == qLo && g.q1 == qHi) || (g.q0 == qHi && g.q1 == qLo));
        if (!touchesOnlyPair) break;
        count++;
        j++;
      }
      if (count >= 2) {
        let acc = liftOpTo4x4(cur, qLo, qHi);
        for (let k = idx + 1; k < j; k++) {
          acc = mulMat4(liftOpTo4x4(stage1[k], qLo, qHi), acc);
        }
        out.push(new GateOp(OP_U2, qLo, qHi, 0.0, acc));
        idx = j;
      } else {
        out.push(cur);
        idx++;
      }
    }
  }
  return out;
}
