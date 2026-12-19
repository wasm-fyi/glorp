module profile_hmm;

import math_util;

@nogc nothrow:

enum uint ALPHABET = 4; // A=0, C=1, G=2, T=3
enum uint MAX_L = 12;   // Maximum motif length
enum uint MAX_STATES = 3 * MAX_L + 3; // BG_L + M[L] + I[L-1] + D[L] + BG_R + END (39)
enum uint MAX_SEQ_LEN = 80;

// State indexing for motif length L:
//   0                 : BG_L (emitting, upstream flank)
//   1 .. L            : M_0 .. M_{L-1} (emitting match states)
//   L+1 .. 2*L-1      : I_0 .. I_{L-2} (emitting insert states)
//   2*L               : BG_R (emitting, downstream flank)
//   2*L+1 .. 3*L      : D_0 .. D_{L-1} (SILENT delete states)
//   3*L+1             : END (terminal silent state)

struct ProfileHMM {
    uint L;
    uint n_emit;   // 2*L + 1
    uint n_silent; // L + 1 (D_0..D_{L-1} + END)
    uint n_states; // 3*L + 2
    uint bg_l;
    uint m_base;
    uint i_base;
    uint bg_r;
    uint d_base;
    uint end_state;

    // Transition probabilities A[u][v], dense over n_states x n_states
    double[MAX_STATES * MAX_STATES] trans;
    // Emission probabilities E[s][sym] for emitting states s < n_emit
    double[MAX_STATES * ALPHABET] emit;
    // Initial state probabilities at t=0 (over n_emit + D_0 via silent entry if desired)
    double[MAX_STATES] pi;
}

void hmm_init_motif(ref ProfileHMM hmm, uint motif_len, const(double)* motif_pwm) {
    hmm.L = motif_len;
    hmm.bg_l = 0;
    hmm.m_base = 1;
    hmm.i_base = 1 + motif_len;
    hmm.bg_r = 2 * motif_len;
    hmm.n_emit = 2 * motif_len + 1;
    hmm.d_base = hmm.n_emit;
    hmm.end_state = 3 * motif_len + 1;
    hmm.n_silent = motif_len + 1;
    hmm.n_states = 3 * motif_len + 2;

    for (size_t i = 0; i < MAX_STATES * MAX_STATES; i++) hmm.trans[i] = 0.0;
    for (size_t i = 0; i < MAX_STATES * ALPHABET; i++) hmm.emit[i] = 0.0;
    for (size_t i = 0; i < MAX_STATES; i++) hmm.pi[i] = 0.0;

    uint S = hmm.n_states;

    // Initial probabilities: start primarily in BG_L, or directly in M_0 / D_0
    hmm.pi[hmm.bg_l] = 0.88;
    hmm.pi[hmm.m_base] = 0.10;
    hmm.pi[hmm.d_base] = 0.02;

    // BG_L -> BG_L, M_0, D_0
    hmm.trans[hmm.bg_l * S + hmm.bg_l] = 0.90;
    hmm.trans[hmm.bg_l * S + hmm.m_base] = 0.09;
    hmm.trans[hmm.bg_l * S + hmm.d_base] = 0.01;

    // BG_R -> BG_R, END
    hmm.trans[hmm.bg_r * S + hmm.bg_r] = 0.92;
    hmm.trans[hmm.bg_r * S + hmm.end_state] = 0.08;

    // Match, Insert, Delete chain
    for (uint k = 0; k < motif_len; k++) {
        uint mk = hmm.m_base + k;
        uint dk = hmm.d_base + k;
        if (k + 1 < motif_len) {
            uint mnext = hmm.m_base + k + 1;
            uint dnext = hmm.d_base + k + 1;
            uint ik = hmm.i_base + k;

            hmm.trans[mk * S + mnext] = 0.86;
            hmm.trans[mk * S + ik]    = 0.07;
            hmm.trans[mk * S + dnext] = 0.07;

            hmm.trans[ik * S + mnext] = 0.72;
            hmm.trans[ik * S + ik]    = 0.22;
            hmm.trans[ik * S + dnext] = 0.06;

            hmm.trans[dk * S + mnext] = 0.76;
            hmm.trans[dk * S + ik]    = 0.04;
            hmm.trans[dk * S + dnext] = 0.20;
        } else {
            // Exit motif into BG_R or END
            hmm.trans[mk * S + hmm.bg_r]      = 0.92;
            hmm.trans[mk * S + hmm.end_state] = 0.08;

            hmm.trans[dk * S + hmm.bg_r]      = 0.92;
            hmm.trans[dk * S + hmm.end_state] = 0.08;
        }
    }

    // Background emissions (slightly AT-rich genomic flank)
    double[ALPHABET] bg_e = [0.28, 0.22, 0.22, 0.28];
    for (uint a = 0; a < ALPHABET; a++) {
        hmm.emit[hmm.bg_l * ALPHABET + a] = bg_e[a];
        hmm.emit[hmm.bg_r * ALPHABET + a] = bg_e[a];
    }

    // Match emissions from initial prior PWM
    for (uint k = 0; k < motif_len; k++) {
        uint mk = hmm.m_base + k;
        for (uint a = 0; a < ALPHABET; a++) {
            hmm.emit[mk * ALPHABET + a] = motif_pwm[k * ALPHABET + a];
        }
        if (k + 1 < motif_len) {
            uint ik = hmm.i_base + k;
            for (uint a = 0; a < ALPHABET; a++) {
                hmm.emit[ik * ALPHABET + a] = 0.25;
            }
        }
    }
}

bool hmm_is_silent(const ref ProfileHMM hmm, uint s) {
    return s >= hmm.n_emit;
}
