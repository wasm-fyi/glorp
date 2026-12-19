module router;

import math_mvp;
import mem;
import tensor;

const uint MAX_TOKENS = 64;
const uint MAX_EXPERTS = 8;
const uint TOP_K = 2;
const uint MAX_CAP = 24;

struct RouterResult {
    double[MAX_TOKENS * MAX_EXPERTS] logits;
    double[MAX_TOKENS * MAX_EXPERTS] probs;
    uint[MAX_TOKENS * TOP_K] top_expert;
    double[MAX_TOKENS * TOP_K] top_weight;
    uint[MAX_EXPERTS * MAX_CAP] bucket_token;
    double[MAX_EXPERTS * MAX_CAP] bucket_weight;
    uint[MAX_EXPERTS] bucket_count;
    uint[MAX_EXPERTS] bucket_overflow;
    double aux_loss;
    double z_loss;
    uint dropped_dispatches;
    uint accepted_dispatches;
}

fn void router_forward_dispatch(
    double* x_norm,
    double* w_gate,
    uint num_tokens,
    uint d_model,
    uint num_experts,
    uint capacity,
    double jitter_eps,
    ulong* rng,
    RouterResult* res
) {
    // 1. Gating linear projection: logits[T, E] = X_norm[T, D] * W_gate[E, D]^T
    tensor::matmul_nt(x_norm, w_gate, &res.logits[0], num_tokens, d_model, num_experts);

    // Optional deterministic multiplicative jitter noise during routing
    if (jitter_eps > 0.0) {
        for (uint i = 0; i < num_tokens * num_experts; i++) {
            double eps = 1.0 + mem::rand_signed(rng) * jitter_eps;
            res.logits[i] *= eps;
        }
    }

    // Clear expert dispatch buckets & tracking stats
    for (uint e = 0; e < num_experts; e++) {
        res.bucket_count[e] = 0;
        res.bucket_overflow[e] = 0;
    }
    res.dropped_dispatches = 0;
    res.accepted_dispatches = 0;

    double[MAX_EXPERTS] p_mean;
    uint[MAX_EXPERTS] primary_counts;
    for (uint e = 0; e < num_experts; e++) {
        p_mean[e] = 0.0;
        primary_counts[e] = 0;
    }

    double z_loss_acc = 0.0;

    // 2. Numerically stable softmax, router z-loss, and Top-2 selection per token
    for (uint t = 0; t < num_tokens; t++) {
        double* row_l = &res.logits[t * num_experts];
        double* row_p = &res.probs[t * num_experts];

        double max_l = row_l[0];
        for (uint e = 1; e < num_experts; e++) {
            if (row_l[e] > max_l) max_l = row_l[e];
        }

        double sum_exp = 0.0;
        for (uint e = 0; e < num_experts; e++) {
            double ev = math_mvp::exp_f64(row_l[e] - max_l);
            row_p[e] = ev;
            sum_exp += ev;
        }

        double log_z = max_l + math_mvp::log_f64(sum_exp);
        z_loss_acc += log_z * log_z;

        double inv_sum = 1.0 / sum_exp;
        for (uint e = 0; e < num_experts; e++) {
            row_p[e] *= inv_sum;
            p_mean[e] += row_p[e];
        }

        // Top-2 argmax selection
        uint e1 = 0;
        double w1 = -1.0;
        uint e2 = 0;
        double w2 = -1.0;
        for (uint e = 0; e < num_experts; e++) {
            double p = row_p[e];
            if (p > w1) {
                w2 = w1;
                e2 = e1;
                w1 = p;
                e1 = e;
            } else if (p > w2) {
                w2 = p;
                e2 = e;
            }
        }

        // Renormalize Top-2 gating weights
        double w_sum = w1 + w2;
        if (w_sum > 1.0e-12) {
            w1 /= w_sum;
            w2 /= w_sum;
        } else {
            w1 = 0.5;
            w2 = 0.5;
        }

        res.top_expert[t * 2 + 0] = e1;
        res.top_expert[t * 2 + 1] = e2;
        res.top_weight[t * 2 + 0] = w1;
        res.top_weight[t * 2 + 1] = w2;

        primary_counts[e1] += 1;
    }

    // 3. Capacity-factor bucket assignment (priority: rank-1 routes before rank-2 routes)
    for (uint k_rank = 0; k_rank < TOP_K; k_rank++) {
        for (uint t = 0; t < num_tokens; t++) {
            uint e = res.top_expert[t * 2 + k_rank];
            double w = res.top_weight[t * 2 + k_rank];
            uint cur = res.bucket_count[e];
            if (cur < capacity) {
                res.bucket_token[e * capacity + cur] = t;
                res.bucket_weight[e * capacity + cur] = w;
                res.bucket_count[e] = cur + 1;
                res.accepted_dispatches += 1;
            } else {
                res.bucket_overflow[e] += 1;
                res.dropped_dispatches += 1;
            }
        }
    }

    // 4. Switch-Transformer load-balancing auxiliary loss: L_aux = E * sum_e (f_e * P_bar_e)
    double inv_t = 1.0 / (double)num_tokens;
    double aux = 0.0;
    for (uint e = 0; e < num_experts; e++) {
        double f_e = (double)primary_counts[e] * inv_t;
        double p_bar_e = p_mean[e] * inv_t;
        aux += f_e * p_bar_e;
    }
    res.aux_loss = (double)num_experts * aux;
    res.z_loss = z_loss_acc * inv_t;
}
