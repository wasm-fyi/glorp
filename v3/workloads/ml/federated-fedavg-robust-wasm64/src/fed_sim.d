module fed_sim;

import math_util;
import datasets;
import robust_agg;

@nogc nothrow:

enum AggMode : uint {
    FEDAVG = 0,
    KRUM = 1,
    MULTI_KRUM = 2,
    TRIMMED_MEAN = 3,
}

struct SimMetrics {
    double test_loss;
    double test_acc;
    uint byz_selected_count;
}

private void local_sgd_update(
    ref const FedDataset ds,
    uint client_id,
    const(double)* global_w,
    double* out_delta,
    double lr,
    double l2_reg,
    uint local_epochs
) {
    double[MODEL_DIM] w;
    double[MODEL_DIM] grad;
    for (uint d = 0; d < MODEL_DIM; d++) w[d] = global_w[d];

    uint base_s = client_id * SAMPLES_PER_CLIENT;
    double inv_n = 1.0 / cast(double)SAMPLES_PER_CLIENT;

    for (uint ep = 0; ep < local_epochs; ep++) {
        for (uint d = 0; d < MODEL_DIM; d++) grad[d] = l2_reg * w[d];

        for (uint s = 0; s < SAMPLES_PER_CLIENT; s++) {
            const(double)* x = &ds.train_x[(base_s + s) * FEAT_DIM];
            uint y = ds.train_y[base_s + s];

            double[NUM_CLASSES] logits;
            double max_l = -1e30;
            for (uint c = 0; c < NUM_CLASSES; c++) {
                double z = 0.0;
                const(double)* wc = &w[c * FEAT_DIM];
                for (uint f = 0; f < FEAT_DIM; f++) z += wc[f] * x[f];
                logits[c] = z;
                if (z > max_l) max_l = z;
            }

            double sum_e = 0.0;
            for (uint c = 0; c < NUM_CLASSES; c++) {
                logits[c] = exp_d(logits[c] - max_l);
                sum_e += logits[c];
            }
            double inv_sum = 1.0 / sum_e;
            for (uint c = 0; c < NUM_CLASSES; c++) {
                double p = logits[c] * inv_sum - (c == y ? 1.0 : 0.0);
                double* gc = &grad[c * FEAT_DIM];
                for (uint f = 0; f < FEAT_DIM; f++) {
                    gc[f] += p * x[f] * inv_n;
                }
            }
        }

        for (uint d = 0; d < MODEL_DIM; d++) {
            w[d] -= lr * grad[d];
        }
    }

    for (uint d = 0; d < MODEL_DIM; d++) {
        out_delta[d] = w[d] - global_w[d];
    }
}

void evaluate_model(ref const FedDataset ds, const(double)* w, out double loss_out, out double acc_out) {
    double total_loss = 0.0;
    uint correct = 0;
    for (uint s = 0; s < TEST_SAMPLES; s++) {
        const(double)* x = &ds.test_x[s * FEAT_DIM];
        uint y = ds.test_y[s];
        double[NUM_CLASSES] logits;
        double max_l = -1e30;
        uint pred = 0;
        for (uint c = 0; c < NUM_CLASSES; c++) {
            double z = 0.0;
            const(double)* wc = &w[c * FEAT_DIM];
            for (uint f = 0; f < FEAT_DIM; f++) z += wc[f] * x[f];
            logits[c] = z;
            if (z > max_l) {
                max_l = z;
                pred = c;
            }
        }
        if (pred == y) correct++;
        double sum_e = 0.0;
        for (uint c = 0; c < NUM_CLASSES; c++) sum_e += exp_d(logits[c] - max_l);
        total_loss += (max_l + ln_d(sum_e)) - logits[y];
    }
    loss_out = total_loss / cast(double)TEST_SAMPLES;
    acc_out = cast(double)correct / cast(double)TEST_SAMPLES;
}

SimMetrics run_federated_training(
    ref const FedDataset ds,
    ref AggWorkspace ws,
    AggMode mode,
    uint n_rounds,
    uint f_byz,
    double* final_weights,
    ref ulong digest
) {
    double[MODEL_DIM] agg_delta;
    for (uint d = 0; d < MODEL_DIM; d++) final_weights[d] = 0.0;

    uint byz_selected = 0;
    ulong rng = 0xFE0A_77AC_0001 + cast(ulong)mode;

    for (uint r = 0; r < n_rounds; r++) {
        double lr = 0.14 / (1.0 + 0.05 * cast(double)r);

        // First (NUM_CLIENTS - f_byz) clients are honest
        uint n_honest = NUM_CLIENTS - f_byz;
        for (uint k = 0; k < n_honest; k++) {
            local_sgd_update(ds, k, final_weights, &ws.client_updates[k * MODEL_DIM], lr, 1e-3, 3);
        }

        // Compute honest mean update to craft realistic Byzantine attacks
        double[MODEL_DIM] honest_mean;
        for (uint d = 0; d < MODEL_DIM; d++) {
            double s = 0.0;
            for (uint k = 0; k < n_honest; k++) s += ws.client_updates[k * MODEL_DIM + d];
            honest_mean[d] = s / cast(double)n_honest;
        }

        // Last f_byz clients inject combined sign-flip scaling & orthogonal noise attacks
        for (uint b = 0; b < f_byz; b++) {
            uint k = n_honest + b;
            double scale = (b % 2 == 0) ? -9.5 : -6.0;
            for (uint d = 0; d < MODEL_DIM; d++) {
                ws.client_updates[k * MODEL_DIM + d] =
                    scale * honest_mean[d] + 0.35 * next_normal(rng);
            }
        }

        if (mode == AggMode.FEDAVG) {
            aggregate_fedavg(ws, NUM_CLIENTS, &agg_delta[0]);
        } else if (mode == AggMode.KRUM) {
            uint top = aggregate_multikrum(ws, NUM_CLIENTS, f_byz, 1, &agg_delta[0]);
            if (top >= n_honest) byz_selected++;
        } else if (mode == AggMode.MULTI_KRUM) {
            uint m_sel = NUM_CLIENTS - f_byz;
            aggregate_multikrum(ws, NUM_CLIENTS, f_byz, m_sel, &agg_delta[0]);
            for (uint j = 0; j < m_sel; j++) {
                if (ws.sorted_idx[j] >= n_honest) byz_selected++;
            }
        } else {
            aggregate_trimmed_mean(ws, NUM_CLIENTS, f_byz, &agg_delta[0]);
        }

        for (uint d = 0; d < MODEL_DIM; d++) {
            double upd = agg_delta[d];
            if (upd > 5.0) upd = 5.0;
            if (upd < -5.0) upd = -5.0;
            final_weights[d] += upd;
        }

        if ((r % 5) == 4) {
            double l, a;
            evaluate_model(ds, final_weights, l, a);
            digest = fnv1a64_f64_quant(digest, l, 10000.0);
            digest = fnv1a64_f64_quant(digest, a, 10000.0);
        }
    }

    SimMetrics m;
    evaluate_model(ds, final_weights, m.test_loss, m.test_acc);
    m.byz_selected_count = byz_selected;
    return m;
}
