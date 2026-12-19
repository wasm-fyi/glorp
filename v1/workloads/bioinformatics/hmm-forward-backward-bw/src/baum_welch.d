module baum_welch;

import math_util;
import profile_hmm;

@nogc nothrow:

struct BWWorkspace {
    double[MAX_SEQ_LEN * MAX_STATES] alpha;
    double[MAX_SEQ_LEN * MAX_STATES] beta;
    double[MAX_SEQ_LEN] scale;
    double z_end;

    // Expected counts accumulated over a batch of sequences
    double[MAX_STATES] pi_counts;
    double[MAX_STATES * MAX_STATES] trans_counts;
    double[MAX_STATES * ALPHABET] emit_counts;
    double[MAX_STATES * MAX_STATES] trans_prior;
    double[MAX_STATES * ALPHABET] emit_prior;

    // Viterbi workspace
    double[MAX_SEQ_LEN * MAX_STATES] vit_score;
    ubyte[MAX_SEQ_LEN * MAX_STATES] vit_back;
    ubyte[MAX_SEQ_LEN] vit_path;
}

void bw_reset_counts(ref BWWorkspace ws, const ref ProfileHMM hmm) {
    uint S = hmm.n_states;
    for (uint s = 0; s < S; s++) {
        ws.pi_counts[s] = 1e-3 * hmm.pi[s];
        for (uint v = 0; v < S; v++) {
            // Weak Dirichlet prior only along valid structural transitions
            double t0 = hmm.trans[s * S + v];
            ws.trans_prior[s * S + v] = (t0 > 0.0) ? 0.05 : 0.0;
            ws.trans_counts[s * S + v] = ws.trans_prior[s * S + v];
        }
        for (uint a = 0; a < ALPHABET; a++) {
            double e0 = hmm.emit[s * ALPHABET + a];
            ws.emit_prior[s * ALPHABET + a] = (e0 > 0.0) ? 0.05 : 0.0;
            ws.emit_counts[s * ALPHABET + a] = ws.emit_prior[s * ALPHABET + a];
        }
    }
}

/// Runs scaled Forward & Backward on sequence seq[0..T] and accumulates posterior expectations.
/// Returns sequence log-likelihood ln P(seq | hmm) and sets max_post_err = max_t |sum_emitting gamma[t][s] - 1|.
double bw_accumulate_seq(
    ref BWWorkspace ws,
    const ref ProfileHMM hmm,
    const(ubyte)* seq,
    uint T,
    ref double max_post_err
) {
    uint S = hmm.n_states;
    uint E = hmm.n_emit;

    // 1. Forward pass (t = 0 .. T-1)
    // At t = 0, emitting states start from pi[s] * emit[s][seq[0]], plus D_0 -> {M_1, I_0, ...} Wait:
    // Actually D_0 can be entered via pi[D_0], propagating silently BEFORE emitting at t=0?
    // Wait: at t=0, seq[0] is emitted by some emitting state: either directly via pi[e] or via pi[D_0..D_k] -> M_{k+1}/I_k!
    // To handle silent D states uniformly at t=0:
    // Initialize silent entry at "virtual t=-1": pre_d[k] = pi[D_k] + sum_{j<k} pre_d[j] * trans[D_j][D_k]
    double[MAX_L] pre_d;
    for (uint k = 0; k < hmm.L; k++) {
        uint dk = hmm.d_base + k;
        double acc = hmm.pi[dk];
        if (k > 0) {
            uint dprev = hmm.d_base + k - 1;
            acc += pre_d[k - 1] * hmm.trans[dprev * S + dk];
        }
        pre_d[k] = acc;
    }

    // t = 0 emitting states
    ubyte x0 = seq[0];
    double c0 = 0.0;
    for (uint s = 0; s < E; s++) {
        double p_entry = hmm.pi[s];
        for (uint k = 0; k < hmm.L; k++) {
            p_entry += pre_d[k] * hmm.trans[(hmm.d_base + k) * S + s];
        }
        double val = p_entry * hmm.emit[s * ALPHABET + x0];
        ws.alpha[s] = val;
        c0 += val;
    }
    if (c0 < 1e-300) c0 = 1e-300;
    ws.scale[0] = c0;
    double inv_c0 = 1.0 / c0;
    for (uint s = 0; s < E; s++) {
        ws.alpha[s] *= inv_c0;
    }
    // Silent D states at t = 0 (entered from emitting states at t=0 or earlier D at t=0)
    for (uint k = 0; k < hmm.L; k++) {
        uint dk = hmm.d_base + k;
        double acc = 0.0;
        for (uint u = 0; u < E; u++) {
            double tr = hmm.trans[u * S + dk];
            if (tr > 0.0) acc += ws.alpha[u] * tr;
        }
        if (k > 0) {
            uint dprev = hmm.d_base + k - 1;
            acc += ws.alpha[dprev] * hmm.trans[dprev * S + dk];
        }
        ws.alpha[dk] = acc;
    }
    ws.alpha[hmm.end_state] = 0.0;

    // t = 1 .. T-1
    for (uint t = 1; t < T; t++) {
        ubyte xt = seq[t];
        uint cur = t * MAX_STATES;
        uint prev = (t - 1) * MAX_STATES;
        double ct = 0.0;

        for (uint v = 0; v < E; v++) {
            double sum_in = 0.0;
            for (uint u = 0; u < hmm.end_state; u++) {
                double tr = hmm.trans[u * S + v];
                if (tr > 0.0) {
                    sum_in += ws.alpha[prev + u] * tr;
                }
            }
            double val = sum_in * hmm.emit[v * ALPHABET + xt];
            ws.alpha[cur + v] = val;
            ct += val;
        }
        if (ct < 1e-300) ct = 1e-300;
        ws.scale[t] = ct;
        double inv_ct = 1.0 / ct;
        for (uint v = 0; v < E; v++) {
            ws.alpha[cur + v] *= inv_ct;
        }

        // Propagate silent delete states at t in topological order D_0 .. D_{L-1}
        for (uint k = 0; k < hmm.L; k++) {
            uint dk = hmm.d_base + k;
            double acc = 0.0;
            for (uint u = 0; u < E; u++) {
                double tr = hmm.trans[u * S + dk];
                if (tr > 0.0) acc += ws.alpha[cur + u] * tr;
            }
            if (k > 0) {
                uint dprev = hmm.d_base + k - 1;
                acc += ws.alpha[cur + dprev] * hmm.trans[dprev * S + dk];
            }
            ws.alpha[cur + dk] = acc;
        }
        ws.alpha[cur + hmm.end_state] = 0.0;
    }

    // Terminal probability Z_end = sum_u alpha_hat[T-1][u] * trans[u][END]
    uint last = (T - 1) * MAX_STATES;
    double z_end = 0.0;
    for (uint u = 0; u < hmm.end_state; u++) {
        double tr = hmm.trans[u * S + hmm.end_state];
        if (tr > 0.0) {
            z_end += ws.alpha[last + u] * tr;
        }
    }
    if (z_end < 1e-300) z_end = 1e-300;
    ws.z_end = z_end;

    double loglik = 0.0;
    for (uint t = 0; t < T; t++) {
        loglik += ln_d(ws.scale[t]);
    }
    loglik += ln_d(z_end);

    // 2. Backward pass (t = T-1 down to 0)
    // At t = T-1, beta_tilde[T-1][u] = trans[u][END] (with D propagating in reverse order!)
    {
        double inv_c = 1.0 / ws.scale[T - 1];
        ws.beta[last + hmm.end_state] = 1.0;
        for (int k = cast(int)hmm.L - 1; k >= 0; k--) {
            uint dk = hmm.d_base + cast(uint)k;
            double acc = hmm.trans[dk * S + hmm.end_state];
            if (cast(uint)k + 1 < hmm.L) {
                uint dnext = hmm.d_base + cast(uint)k + 1;
                acc += hmm.trans[dk * S + dnext] * (ws.beta[last + dnext] * ws.scale[T - 1]);
            }
            ws.beta[last + dk] = acc * inv_c;
        }
        for (uint u = 0; u < E; u++) {
            double acc = hmm.trans[u * S + hmm.end_state];
            for (uint k = 0; k < hmm.L; k++) {
                uint dk = hmm.d_base + k;
                double tr = hmm.trans[u * S + dk];
                if (tr > 0.0) {
                    acc += tr * (ws.beta[last + dk] * ws.scale[T - 1]);
                }
            }
            ws.beta[last + u] = acc * inv_c;
        }
    }

    for (int t = cast(int)T - 2; t >= 0; t--) {
        uint cur = cast(uint)t * MAX_STATES;
        uint nxt = (cast(uint)t + 1) * MAX_STATES;
        ubyte xnext = seq[t + 1];
        double inv_c = 1.0 / ws.scale[t];

        ws.beta[cur + hmm.end_state] = 0.0;

        // First compute emitting-next contribution into silent D_k (reverse order k = L-1 .. 0)
        for (int k = cast(int)hmm.L - 1; k >= 0; k--) {
            uint dk = hmm.d_base + cast(uint)k;
            double acc = 0.0;
            for (uint v = 0; v < E; v++) {
                double tr = hmm.trans[dk * S + v];
                if (tr > 0.0) {
                    acc += tr * hmm.emit[v * ALPHABET + xnext] * ws.beta[nxt + v];
                }
            }
            if (cast(uint)k + 1 < hmm.L) {
                uint dnext = hmm.d_base + cast(uint)k + 1;
                acc += hmm.trans[dk * S + dnext] * (ws.beta[cur + dnext] * ws.scale[t]);
            }
            ws.beta[cur + dk] = acc * inv_c;
        }

        // Emitting states u at time t can step to emitting v at t+1 OR silent dk at time t
        for (uint u = 0; u < E; u++) {
            double acc = 0.0;
            for (uint v = 0; v < E; v++) {
                double tr = hmm.trans[u * S + v];
                if (tr > 0.0) {
                    acc += tr * hmm.emit[v * ALPHABET + xnext] * ws.beta[nxt + v];
                }
            }
            for (uint k = 0; k < hmm.L; k++) {
                uint dk = hmm.d_base + k;
                double tr = hmm.trans[u * S + dk];
                if (tr > 0.0) {
                    acc += tr * (ws.beta[cur + dk] * ws.scale[t]);
                }
            }
            ws.beta[cur + u] = acc * inv_c;
        }
    }

    // 3. Accumulate posteriors & check invariant: sum_u gamma[t][u] == 1.0 over emitting states!
    double inv_z = 1.0 / z_end;

    // Initial state pi counts at t=0:
    // Emitting initial states: pi[s] * emit[s][x0] * beta_hat[0][s] / z_end
    for (uint s = 0; s < E; s++) {
        if (hmm.pi[s] > 0.0) {
            ws.pi_counts[s] += hmm.pi[s] * hmm.emit[s * ALPHABET + x0] * ws.beta[s] * inv_z;
        }
    }
    // Initial D_0 path: pre_d[k] entering emitting state s at t=0
    if (hmm.pi[hmm.d_base] > 0.0) {
        double p_d0 = 0.0;
        for (uint s = 0; s < E; s++) {
            double tr = hmm.trans[hmm.d_base * S + s];
            if (tr > 0.0) {
                p_d0 += hmm.pi[hmm.d_base] * tr * hmm.emit[s * ALPHABET + x0] * ws.beta[s] * inv_z;
            }
        }
        // Plus through D_1 if D_0 -> D_1 -> M_2
        if (hmm.L >= 2) {
            uint d0 = hmm.d_base;
            uint d1 = hmm.d_base + 1;
            double tr01 = hmm.trans[d0 * S + d1];
            for (uint s = 0; s < E; s++) {
                double tr1s = hmm.trans[d1 * S + s];
                if (tr1s > 0.0) {
                    p_d0 += hmm.pi[d0] * tr01 * tr1s * hmm.emit[s * ALPHABET + x0] * ws.beta[s] * inv_z;
                }
            }
        }
        ws.pi_counts[hmm.d_base] += p_d0;
    }

    for (uint t = 0; t < T; t++) {
        uint cur = t * MAX_STATES;
        ubyte xt = seq[t];
        double ct = ws.scale[t];
        double emit_sum = 0.0;

        // Emission posteriors at time t
        for (uint s = 0; s < E; s++) {
            double gamma_ts = ws.alpha[cur + s] * ws.beta[cur + s] * ct * inv_z;
            emit_sum += gamma_ts;
            ws.emit_counts[s * ALPHABET + xt] += gamma_ts;
        }
        double err = fabs_d(emit_sum - 1.0);
        if (err > max_post_err) max_post_err = err;

        // Same-step silent transitions u -> D_k at time t
        for (uint k = 0; k < hmm.L; k++) {
            uint dk = hmm.d_base + k;
            double b_dk = ws.beta[cur + dk] * ct * inv_z;
            for (uint u = 0; u < E; u++) {
                double tr = hmm.trans[u * S + dk];
                if (tr > 0.0) {
                    ws.trans_counts[u * S + dk] += ws.alpha[cur + u] * tr * b_dk;
                }
            }
            if (k > 0) {
                uint dprev = hmm.d_base + k - 1;
                double tr = hmm.trans[dprev * S + dk];
                if (tr > 0.0) {
                    ws.trans_counts[dprev * S + dk] += ws.alpha[cur + dprev] * tr * b_dk;
                }
            }
        }

        // Cross-step transitions u(t) -> v(t+1)
        if (t + 1 < T) {
            uint nxt = (t + 1) * MAX_STATES;
            ubyte xnext = seq[t + 1];
            for (uint u = 0; u < hmm.end_state; u++) {
                double a_u = ws.alpha[cur + u];
                if (a_u == 0.0) continue;
                for (uint v = 0; v < E; v++) {
                    double tr = hmm.trans[u * S + v];
                    if (tr > 0.0) {
                        double xi = a_u * tr * hmm.emit[v * ALPHABET + xnext] * ws.beta[nxt + v] * inv_z;
                        ws.trans_counts[u * S + v] += xi;
                    }
                }
            }
        } else {
            // Terminal transitions u(T-1) -> END
            for (uint u = 0; u < hmm.end_state; u++) {
                double tr = hmm.trans[u * S + hmm.end_state];
                if (tr > 0.0) {
                    ws.trans_counts[u * S + hmm.end_state] += ws.alpha[cur + u] * tr * inv_z;
                }
            }
        }
    }

    return loglik;
}

void bw_maximize(ref BWWorkspace ws, ref ProfileHMM hmm) {
    uint S = hmm.n_states;
    uint E = hmm.n_emit;

    double pi_sum = 0.0;
    for (uint s = 0; s < hmm.end_state; s++) pi_sum += ws.pi_counts[s];
    if (pi_sum > 0.0) {
        for (uint s = 0; s < hmm.end_state; s++) {
            hmm.pi[s] = ws.pi_counts[s] / pi_sum;
        }
    }

    for (uint u = 0; u < hmm.end_state; u++) {
        double row_sum = 0.0;
        for (uint v = 0; v < S; v++) {
            row_sum += ws.trans_counts[u * S + v];
        }
        if (row_sum > 0.0) {
            for (uint v = 0; v < S; v++) {
                if (hmm.trans[u * S + v] > 0.0) {
                    hmm.trans[u * S + v] = ws.trans_counts[u * S + v] / row_sum;
                }
            }
        }
    }

    for (uint s = 0; s < E; s++) {
        double e_sum = 0.0;
        for (uint a = 0; a < ALPHABET; a++) {
            e_sum += ws.emit_counts[s * ALPHABET + a];
        }
        if (e_sum > 0.0) {
            for (uint a = 0; a < ALPHABET; a++) {
                hmm.emit[s * ALPHABET + a] = ws.emit_counts[s * ALPHABET + a] / e_sum;
            }
        }
    }
}

struct MotifHit {
    double log_score;
    uint start_pos;
    uint end_pos;
    uint match_count;
    uint indel_count;
}

MotifHit viterbi_decode(ref BWWorkspace ws, const ref ProfileHMM hmm, const(ubyte)* seq, uint T) {
    enum double NEG_INF = -1e100;
    uint S = hmm.n_states;
    uint E = hmm.n_emit;

    for (uint t = 0; t < T; t++) {
        uint off = t * MAX_STATES;
        for (uint s = 0; s < S; s++) {
            ws.vit_score[off + s] = NEG_INF;
            ws.vit_back[off + s] = 255;
        }
    }

    // t = 0
    for (uint s = 0; s < E; s++) {
        if (hmm.pi[s] > 0.0 && hmm.emit[s * ALPHABET + seq[0]] > 0.0) {
            ws.vit_score[s] = ln_d(hmm.pi[s]) + ln_d(hmm.emit[s * ALPHABET + seq[0]]);
            ws.vit_back[s] = 254; // start
        }
    }
    for (uint k = 0; k < hmm.L; k++) {
        uint dk = hmm.d_base + k;
        double best = NEG_INF;
        ubyte bp = 255;
        if (hmm.pi[dk] > 0.0) {
            best = ln_d(hmm.pi[dk]);
            bp = 254;
        }
        for (uint u = 0; u < E; u++) {
            double tr = hmm.trans[u * S + dk];
            if (tr > 0.0 && ws.vit_score[u] > NEG_INF / 2.0) {
                double cand = ws.vit_score[u] + ln_d(tr);
                if (cand > best) {
                    best = cand;
                    bp = cast(ubyte)u;
                }
            }
        }
        if (k > 0) {
            uint dprev = hmm.d_base + k - 1;
            double tr = hmm.trans[dprev * S + dk];
            if (tr > 0.0 && ws.vit_score[dprev] > NEG_INF / 2.0) {
                double cand = ws.vit_score[dprev] + ln_d(tr);
                if (cand > best) {
                    best = cand;
                    bp = cast(ubyte)dprev;
                }
            }
        }
        ws.vit_score[dk] = best;
        ws.vit_back[dk] = bp;
    }

    for (uint t = 1; t < T; t++) {
        uint cur = t * MAX_STATES;
        uint prev = (t - 1) * MAX_STATES;
        ubyte xt = seq[t];

        for (uint v = 0; v < E; v++) {
            double em = hmm.emit[v * ALPHABET + xt];
            if (em <= 0.0) continue;
            double le = ln_d(em);
            double best = NEG_INF;
            ubyte bp = 255;
            for (uint u = 0; u < hmm.end_state; u++) {
                double tr = hmm.trans[u * S + v];
                if (tr > 0.0 && ws.vit_score[prev + u] > NEG_INF / 2.0) {
                    double cand = ws.vit_score[prev + u] + ln_d(tr) + le;
                    if (cand > best) {
                        best = cand;
                        bp = cast(ubyte)u;
                    }
                }
            }
            ws.vit_score[cur + v] = best;
            ws.vit_back[cur + v] = bp;
        }

        for (uint k = 0; k < hmm.L; k++) {
            uint dk = hmm.d_base + k;
            double best = NEG_INF;
            ubyte bp = 255;
            for (uint u = 0; u < E; u++) {
                double tr = hmm.trans[u * S + dk];
                if (tr > 0.0 && ws.vit_score[cur + u] > NEG_INF / 2.0) {
                    double cand = ws.vit_score[cur + u] + ln_d(tr);
                    if (cand > best) {
                        best = cand;
                        bp = cast(ubyte)u;
                    }
                }
            }
            if (k > 0) {
                uint dprev = hmm.d_base + k - 1;
                double tr = hmm.trans[dprev * S + dk];
                if (tr > 0.0 && ws.vit_score[cur + dprev] > NEG_INF / 2.0) {
                    double cand = ws.vit_score[cur + dprev] + ln_d(tr);
                    if (cand > best) {
                        best = cand;
                        bp = cast(ubyte)dprev;
                    }
                }
            }
            ws.vit_score[cur + dk] = best;
            ws.vit_back[cur + dk] = bp;
        }
    }

    uint last = (T - 1) * MAX_STATES;
    double best_end = NEG_INF;
    uint cur_s = hmm.bg_r;
    for (uint u = 0; u < hmm.end_state; u++) {
        double tr = hmm.trans[u * S + hmm.end_state];
        if (tr > 0.0 && ws.vit_score[last + u] > NEG_INF / 2.0) {
            double cand = ws.vit_score[last + u] + ln_d(tr);
            if (cand > best_end) {
                best_end = cand;
                cur_s = u;
            }
        }
    }

    MotifHit hit;
    hit.log_score = best_end;
    hit.start_pos = T;
    hit.end_pos = 0;
    hit.match_count = 0;
    hit.indel_count = 0;

    int t_idx = cast(int)T - 1;
    while (t_idx >= 0 && cur_s < hmm.end_state) {
        if (!hmm_is_silent(hmm, cur_s)) {
            ws.vit_path[t_idx] = cast(ubyte)cur_s;
            if (cur_s >= hmm.m_base && cur_s < hmm.i_base) {
                hit.match_count++;
                if (cast(uint)t_idx < hit.start_pos) hit.start_pos = cast(uint)t_idx;
                if (cast(uint)t_idx + 1 > hit.end_pos) hit.end_pos = cast(uint)t_idx + 1;
            } else if (cur_s >= hmm.i_base && cur_s < hmm.bg_r) {
                hit.indel_count++;
            }
        } else {
            hit.indel_count++;
        }

        ubyte prev_s = ws.vit_back[cast(uint)t_idx * MAX_STATES + cur_s];
        if (!hmm_is_silent(hmm, cur_s)) {
            t_idx--;
        }
        if (prev_s >= 254) break;
        cur_s = prev_s;
    }

    return hit;
}
