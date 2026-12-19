module clifford_stabilizer;

import math_util;

// Aaronson-Gottesman CHP Clifford Quantum Stabilizer Simulator (64 qubits):
// Stores the 2N x (2N + 1) symplectic tableau over GF(2) bit-packed into 64-bit
// words per row, with ulong[<2>] SIMD128 vector XOR operations for rowsum.
// Verifies:
//   1. 64-qubit GHZ entangled state (exact 64-way correlation on collapse)
//   2. 12-layer deep random Clifford scrambling circuit + full Z-basis readout
//   3. [[7,1,3]] Steane quantum error-correcting code encoding, X & Z error
//      injection, and 6-ancilla syndrome extraction matching exact error qubit.

const int NQ = 64;
const int NROWS = 2 * NQ; // 0..63 = destabilizers, 64..127 = stabilizers

struct Tableau {
    ulong[NROWS] x;
    ulong[NROWS] z;
    uint[NROWS] r; // phase bit: 0 -> +1, 1 -> -1
}

Tableau g_tab;

fn void tab_init(Tableau* t) {
    for (int i = 0; i < NQ; i++) {
        ulong bit = 1UL << (ulong)i;
        // Destabilizer i = X_i
        t.x[i] = bit;
        t.z[i] = 0;
        t.r[i] = 0;
        // Stabilizer i = Z_i
        t.x[i + NQ] = 0;
        t.z[i + NQ] = bit;
        t.r[i + NQ] = 0;
    }
}

fn uint popcount64(ulong v) {
    v = v - ((v >> 1) & 0x5555555555555555UL);
    v = (v & 0x3333333333333333UL) + ((v >> 2) & 0x3333333333333333UL);
    return (uint)((((v + (v >> 4)) & 0x0F0F0F0F0F0F0F0FUL) * 0x0101010101010101UL) >> 56);
}

// Multiply Pauli row h := row i * row h (Aaronson-Gottesman rowsum)
// Phase factor g(x1,z1,x2,z2):
//   +1 (mod 4) when (x1,z1)->(x2,z2) is X->Y, Y->Z, Z->X
//   -1 (mod 4) when (x1,z1)->(x2,z2) is Y->X, Z->Y, X->Z
fn void rowsum(Tableau* t, int h, int i) {
    ulong x1 = t.x[i];
    ulong z1 = t.z[i];
    ulong x2 = t.x[h];
    ulong z2 = t.z[h];

    // Bit-parallel Pauli product phase tracking across all 64 qubits simultaneously:
    // +1 cases: (x1&~z1 & x2&z2) | (x1&z1 & ~x2&z2) | (~x1&z1 & x2&~z2)
    // -1 cases: (x1&z1 & x2&~z2) | (~x1&z1 & x2&z2) | (x1&~z1 & ~x2&z2)
    ulong pos_mask = (x1 & ~z1 & x2 & z2)
                   | (x1 & z1 & ~x2 & z2)
                   | (~x1 & z1 & x2 & ~z2);
    ulong neg_mask = (x1 & z1 & x2 & ~z2)
                   | (~x1 & z1 & x2 & z2)
                   | (x1 & ~z1 & ~x2 & z2);

    int sum = 2 * (int)t.r[h] + 2 * (int)t.r[i] + (int)popcount64(pos_mask) - (int)popcount64(neg_mask);
    // sum mod 4 is always 0 or 2 for commuting/anticommuting stabilized products
    t.r[h] = (((sum % 4) + 4) % 4) == 2 ? 1 : 0;

    // SIMD128 ulong[<2>] simultaneous XOR update of (x, z) bitmasks
    ulong[<2>] vh = { x2, z2 };
    ulong[<2>] vi = { x1, z1 };
    ulong[<2>] vn = vh ^ vi;
    t.x[h] = vn[0];
    t.z[h] = vn[1];
}

// Hadamard gate on qubit a: X <-> Z, phase flips if both X and Z set
fn void gate_h(Tableau* t, int a) {
    ulong bit = 1UL << (ulong)a;
    for (int i = 0; i < NROWS; i++) {
        bool x = (t.x[i] & bit) != 0;
        bool z = (t.z[i] & bit) != 0;
        if (x && z) t.r[i] ^= 1;
        if (x != z) {
            t.x[i] ^= bit;
            t.z[i] ^= bit;
        }
    }
}

// Phase gate S on qubit a: X -> Y, Z -> Z
fn void gate_s(Tableau* t, int a) {
    ulong bit = 1UL << (ulong)a;
    for (int i = 0; i < NROWS; i++) {
        bool x = (t.x[i] & bit) != 0;
        bool z = (t.z[i] & bit) != 0;
        if (x && z) t.r[i] ^= 1;
        if (x) t.z[i] ^= bit;
    }
}

// CNOT gate: control a, target b
fn void gate_cnot(Tableau* t, int a, int b) {
    ulong ba = 1UL << (ulong)a;
    ulong bb = 1UL << (ulong)b;
    for (int i = 0; i < NROWS; i++) {
        bool xa = (t.x[i] & ba) != 0;
        bool za = (t.z[i] & ba) != 0;
        bool xb = (t.x[i] & bb) != 0;
        bool zb = (t.z[i] & bb) != 0;
        if (xa && zb && (xb == za)) {
            t.r[i] ^= 1;
        }
        if (xa) t.x[i] ^= bb;
        if (zb) t.z[i] ^= ba;
    }
}

fn void gate_cz(Tableau* t, int a, int b) {
    gate_h(t, b);
    gate_cnot(t, a, b);
    gate_h(t, b);
}

fn void gate_x(Tableau* t, int a) {
    ulong bit = 1UL << (ulong)a;
    for (int i = 0; i < NROWS; i++) {
        if ((t.z[i] & bit) != 0) t.r[i] ^= 1;
    }
}

fn void gate_z(Tableau* t, int a) {
    ulong bit = 1UL << (ulong)a;
    for (int i = 0; i < NROWS; i++) {
        if ((t.x[i] & bit) != 0) t.r[i] ^= 1;
    }
}

// Projective Z-basis measurement on qubit a
fn uint measure_z(Tableau* t, int a, ulong* rng) {
    ulong bit = 1UL << (ulong)a;
    int p = -1;
    for (int i = NQ; i < NROWS; i++) {
        if ((t.x[i] & bit) != 0) {
            p = i;
            break;
        }
    }

    if (p >= 0) {
        // Random outcome: anticommuting stabilizer p exists
        for (int i = 0; i < NROWS; i++) {
            if (i != p && (t.x[i] & bit) != 0) {
                rowsum(t, i, p);
            }
        }
        t.x[p - NQ] = t.x[p];
        t.z[p - NQ] = t.z[p];
        t.r[p - NQ] = t.r[p];

        uint outcome = (uint)(math_util::splitmix64(rng) & 1UL);
        t.x[p] = 0;
        t.z[p] = bit;
        t.r[p] = outcome;
        return outcome;
    } else {
        // Deterministic outcome: compute scratch row product of stabilizers where destabilizer has X_a
        ulong scr_x = 0;
        ulong scr_z = 0;
        uint scr_r = 0;
        for (int i = 0; i < NQ; i++) {
            if ((t.x[i] & bit) != 0) {
                int s = i + NQ;
                ulong x1 = t.x[s];
                ulong z1 = t.z[s];
                ulong pos_m = (x1 & ~z1 & scr_x & scr_z) | (x1 & z1 & ~scr_x & scr_z) | (~x1 & z1 & scr_x & ~scr_z);
                ulong neg_m = (x1 & z1 & scr_x & ~scr_z) | (~x1 & z1 & scr_x & scr_z) | (x1 & ~z1 & ~scr_x & scr_z);
                int sum = 2 * (int)scr_r + 2 * (int)t.r[s] + (int)popcount64(pos_m) - (int)popcount64(neg_m);
                scr_r = (((sum % 4) + 4) % 4) == 2 ? 1 : 0;
                scr_x ^= x1;
                scr_z ^= z1;
            }
        }
        return scr_r;
    }
}

fn ulong run_clifford_stabilizer() {
    Tableau* t = &g_tab;
    ulong rng = 0x517CC1B727220A95UL;
    ulong h = math_util::fnv1a_init();

    // Circuit 1: 64-qubit GHZ state verification
    tab_init(t);
    gate_h(t, 0);
    for (int q = 0; q < NQ - 1; q++) {
        gate_cnot(t, q, q + 1);
    }
    uint first_bit = measure_z(t, 0, &rng);
    for (int q = 1; q < NQ; q++) {
        uint bit = measure_z(t, q, &rng);
        if (bit != first_bit) return 0xDEAD000500000001UL;
    }
    h = math_util::fnv1a_u64(h, (ulong)first_bit);

    // Circuit 2: 12-layer deep random Clifford scrambling on 64 qubits + full readout (4 shots)
    for (int shot = 0; shot < 4; shot++) {
        tab_init(t);
        for (int layer = 0; layer < 12; layer++) {
            for (int q = 0; q < NQ; q++) {
                ulong r = math_util::splitmix64(&rng);
                uint g = (uint)(r & 3UL);
                if (g == 0) {
                    gate_h(t, q);
                } else if (g == 1) {
                    gate_s(t, q);
                } else if (g == 2) {
                    gate_h(t, q);
                    gate_s(t, q);
                }
            }
            int offset = layer & 1;
            for (int q = offset; q + 1 < NQ; q += 2) {
                ulong r = math_util::splitmix64(&rng);
                if ((r & 1UL) == 0) {
                    gate_cnot(t, q, q + 1);
                } else {
                    gate_cz(t, q, q + 1);
                }
            }
            // Long-range entangling strides
            for (int k = 0; k < 8; k++) {
                int a = (int)(math_util::splitmix64(&rng) & 63UL);
                int b = (a + 1 + (int)(math_util::splitmix64(&rng) % 63UL)) & 63;
                gate_cnot(t, a, b);
            }
        }
        ulong readout = 0;
        for (int q = 0; q < NQ; q++) {
            if (measure_z(t, q, &rng) != 0) readout |= (1UL << (ulong)q);
        }
        h = math_util::fnv1a_u64(h, readout);
    }

    // Circuit 3: [[7,1,3]] Steane CSS code encoding + syndrome verification for every single-qubit X & Z error
    // Data qubits: 0..6, Ancilla qubits: 7..12 (3 Z-stabilizers + 3 X-stabilizers)
    // Hamming [7,4,3] parity-check matrix rows (1-indexed columns 1..7 -> qubits 0..6):
    //   S0: qubits {3,4,5,6} (bit 2 = 4)
    //   S1: qubits {1,2,5,6} (bit 1 = 2)
    //   S2: qubits {0,2,4,6} (bit 0 = 1) ->Wait: standard 1-indexed binary:
    //   col j (1..7): qubit (j-1) participates in check bit b iff (j & (1<<b)) != 0
    for (int err_q = 0; err_q < 7; err_q++) {
        tab_init(t);
        // Prepare logical |0>_L of [[7,1,3]] Steane code:
        // Put generator pivots 0,1,3 in |+> (qubits 0,1,3 -> 1-based 1,2,4? Standard encoding:)
        // Start in |0000000>, apply H on {0,1,3}? Let's use explicit CSS parity encoding:
        // Codewords of dual Hamming [7,3,4] spanned by rows:
        //   g0 = {0,2,4,6}, g1 = {1,2,5,6}, g2 = {3,4,5,6}
        gate_h(t, 0);
        gate_cnot(t, 0, 2); gate_cnot(t, 0, 4); gate_cnot(t, 0, 6);
        gate_h(t, 1);
        gate_cnot(t, 1, 2); gate_cnot(t, 1, 5); gate_cnot(t, 1, 6);
        gate_h(t, 3);
        gate_cnot(t, 3, 4); gate_cnot(t, 3, 5); gate_cnot(t, 3, 6);

        // Inject both X and Z error on err_q (Y error)
        gate_x(t, err_q);
        gate_z(t, err_q);

        // Measure 3 Z-stabilizers (detect X error) into ancillas 7, 8, 9
        uint x_syn = 0;
        for (int b = 0; b < 3; b++) {
            int anc = 7 + b;
            for (int q = 0; q < 7; q++) {
                if (((q + 1) & (1 << b)) != 0) {
                    gate_cnot(t, q, anc);
                }
            }
            if (measure_z(t, anc, &rng) != 0) x_syn |= (1u << (uint)b);
        }

        // Measure 3 X-stabilizers (detect Z error) into ancillas 10, 11, 12
        uint z_syn = 0;
        for (int b = 0; b < 3; b++) {
            int anc = 10 + b;
            gate_h(t, anc);
            for (int q = 0; q < 7; q++) {
                if (((q + 1) & (1 << b)) != 0) {
                    gate_cnot(t, anc, q);
                }
            }
            gate_h(t, anc);
            if (measure_z(t, anc, &rng) != 0) z_syn |= (1u << (uint)b);
        }

        // Exact Steane syndrome must equal (err_q + 1) for both X and Z errors!
        if (x_syn != (uint)(err_q + 1) || z_syn != (uint)(err_q + 1)) {
            return 0xDEAD000500000010UL | (ulong)((x_syn << 8) | z_syn);
        }
        h = math_util::fnv1a_u64(h, (ulong)((x_syn << 4) | z_syn));
    }

    return h;
}
