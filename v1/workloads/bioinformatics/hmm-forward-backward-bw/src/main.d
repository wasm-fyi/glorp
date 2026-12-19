module main;

import math_util;
import profile_hmm;
import baum_welch;
import corpus;

@nogc nothrow:

private __gshared BWWorkspace g_ws;
private __gshared SeqBatch g_batch;
private __gshared ProfileHMM g_hmm;

private ulong run_motif_em(
    ulong seed,
    uint motif_len,
    const(double)* true_pwm,
    const(double)* init_pwm,
    uint iters
) {
    synth_motif_batch(g_batch, seed, motif_len, true_pwm);
    hmm_init_motif(g_hmm, motif_len, init_pwm);

    ulong h = 14695981039346656037UL;
    double prev_ll = -1e300;
    double max_post_err = 0.0;

    for (uint it = 0; it < iters; it++) {
        bw_reset_counts(g_ws, g_hmm);
        double total_ll = 0.0;
        for (uint s = 0; s < NUM_SEQS; s++) {
            double seq_ll = bw_accumulate_seq(
                g_ws,
                g_hmm,
                &g_batch.data[s * MAX_SEQ_LEN],
                g_batch.lens[s],
                max_post_err
            );
            total_ll += seq_ll;
        }
        // Check Forward-Backward posterior sum-to-1 invariant
        if (max_post_err > 1e-8) return 0xBAD00001UL;
        // Check Baum-Welch EM monotonicity (with small tolerance for Dirichlet prior MAP step)
        if (it > 0 && total_ll < prev_ll - 0.5) return 0xBAD00002UL;
        prev_ll = total_ll;

        bw_maximize(g_ws, g_hmm);
        h = fnv1a64_f64_quant(h, total_ll, 10000.0);
    }

    // Hash learned PWM parameters and transition matrix
    for (uint k = 0; k < motif_len; k++) {
        uint mk = g_hmm.m_base + k;
        for (uint a = 0; a < ALPHABET; a++) {
            h = fnv1a64_f64_quant(h, g_hmm.emit[mk * ALPHABET + a], 1000000.0);
        }
    }
    uint S = g_hmm.n_states;
    for (uint u = 0; u < g_hmm.end_state; u++) {
        for (uint v = 0; v < S; v++) {
            double tr = g_hmm.trans[u * S + v];
            if (tr > 0.0) {
                h = fnv1a64_f64_quant(h, tr, 1000000.0);
            }
        }
    }

    // Decode all sequences via Viterbi on the trained profile-HMM
    for (uint s = 0; s < NUM_SEQS; s++) {
        MotifHit hit = viterbi_decode(g_ws, g_hmm, &g_batch.data[s * MAX_SEQ_LEN], g_batch.lens[s]);
        h = fnv1a64_u64(h, hit.start_pos);
        h = fnv1a64_u64(h, hit.end_pos);
        h = fnv1a64_u64(h, hit.match_count);
        h = fnv1a64_u64(h, hit.indel_count);
        h = fnv1a64_f64_quant(h, hit.log_score, 10000.0);
    }

    return h;
}

extern(C) ulong benchmark() {
    // True motif 1: 10-bp consensus-like regulatory motif (CTATAAATAG)
    static immutable double[10 * ALPHABET] true_pwm1 = [
        0.05, 0.85, 0.05, 0.05, // C
        0.04, 0.04, 0.04, 0.88, // T
        0.86, 0.05, 0.05, 0.04, // A
        0.05, 0.05, 0.04, 0.86, // T
        0.88, 0.04, 0.04, 0.04, // A
        0.84, 0.04, 0.08, 0.04, // A
        0.82, 0.06, 0.06, 0.06, // A
        0.04, 0.04, 0.04, 0.88, // T
        0.80, 0.05, 0.10, 0.05, // A
        0.05, 0.05, 0.85, 0.05, // G
    ];
    // Weakly informed initial PWM prior before Baum-Welch training
    static immutable double[10 * ALPHABET] init_pwm1 = [
        0.20, 0.40, 0.20, 0.20,
        0.20, 0.20, 0.20, 0.40,
        0.40, 0.20, 0.20, 0.20,
        0.20, 0.20, 0.20, 0.40,
        0.40, 0.20, 0.20, 0.20,
        0.40, 0.20, 0.20, 0.20,
        0.40, 0.20, 0.20, 0.20,
        0.20, 0.20, 0.20, 0.40,
        0.40, 0.20, 0.20, 0.20,
        0.20, 0.20, 0.40, 0.20,
    ];

    // True motif 2: 12-bp palindromic transcription-factor binding motif (GCGTAACGTACG)
    static immutable double[12 * ALPHABET] true_pwm2 = [
        0.05, 0.05, 0.85, 0.05, // G
        0.05, 0.85, 0.05, 0.05, // C
        0.05, 0.05, 0.85, 0.05, // G
        0.04, 0.06, 0.04, 0.86, // T
        0.84, 0.06, 0.06, 0.04, // A
        0.78, 0.08, 0.08, 0.06, // A
        0.06, 0.78, 0.08, 0.08, // C
        0.04, 0.06, 0.84, 0.06, // G
        0.04, 0.04, 0.06, 0.86, // T
        0.85, 0.05, 0.05, 0.05, // A
        0.05, 0.85, 0.05, 0.05, // C
        0.05, 0.05, 0.85, 0.05, // G
    ];
    static immutable double[12 * ALPHABET] init_pwm2 = [
        0.20, 0.20, 0.40, 0.20,
        0.20, 0.40, 0.20, 0.20,
        0.20, 0.20, 0.40, 0.20,
        0.20, 0.20, 0.20, 0.40,
        0.40, 0.20, 0.20, 0.20,
        0.40, 0.20, 0.20, 0.20,
        0.20, 0.40, 0.20, 0.20,
        0.20, 0.20, 0.40, 0.20,
        0.20, 0.20, 0.20, 0.40,
        0.40, 0.20, 0.20, 0.20,
        0.20, 0.40, 0.20, 0.20,
        0.20, 0.20, 0.40, 0.20,
    ];

    ulong h1 = run_motif_em(0x42574D4F54494601UL, 10, true_pwm1.ptr, init_pwm1.ptr, 12);
    if (h1 == 0xBAD00001UL || h1 == 0xBAD00002UL) return h1;

    ulong h2 = run_motif_em(0x42574D4F54494602UL, 12, true_pwm2.ptr, init_pwm2.ptr, 12);
    if (h2 == 0xBAD00001UL || h2 == 0xBAD00002UL) return h2;

    return fnv1a64_u64(h1, h2);
}
