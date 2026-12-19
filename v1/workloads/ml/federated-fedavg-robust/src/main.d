module main;

import math_util;
import datasets;
import robust_agg;
import fed_sim;

@nogc nothrow:

private __gshared FedDataset g_ds;
private __gshared AggWorkspace g_ws;
private __gshared double[MODEL_DIM] g_weights;

private bool verify_robust_kat() {
    // Construct 10 client vectors: 7 tightly clustered near +1.0, 3 extreme outliers at -50.0 / +80.0
    for (uint k = 0; k < 7; k++) {
        double eps = 0.01 * cast(double)(cast(int)k - 3);
        for (uint d = 0; d < MODEL_DIM; d++) {
            g_ws.client_updates[k * MODEL_DIM + d] = 1.0 + eps;
        }
    }
    for (uint k = 7; k < 10; k++) {
        double val = (k == 7) ? -50.0 : 80.0;
        for (uint d = 0; d < MODEL_DIM; d++) {
            g_ws.client_updates[k * MODEL_DIM + d] = val;
        }
    }

    double[MODEL_DIM] out_krum;
    uint best = aggregate_multikrum(g_ws, 10, 3, 1, &out_krum[0]);
    if (best >= 7) return false;
    if (fabs_d(out_krum[0] - 1.0) > 0.05) return false;

    double[MODEL_DIM] out_tm;
    aggregate_trimmed_mean(g_ws, 10, 3, &out_tm[0]);
    // Trimming 3 lowest (-50, 0.97, 0.98) and 3 highest (1.03, 80, 80) leaves {0.99, 1.00, 1.01, 1.02} -> mean 1.005
    if (fabs_d(out_tm[0] - 1.005) > 1e-6) return false;

    return true;
}

extern(C) ulong benchmark() {
    if (!verify_robust_kat()) return 0xDEAD0001UL;

    generate_federated_dataset(g_ds, 0xFED0_A77C_2026_0001UL);
    ulong h = 14695981039346656037UL;

    SimMetrics m_avg = run_federated_training(g_ds, g_ws, AggMode.FEDAVG, 20, 4, &g_weights[0], h);
    SimMetrics m_krum = run_federated_training(g_ds, g_ws, AggMode.KRUM, 20, 4, &g_weights[0], h);
    SimMetrics m_mk = run_federated_training(g_ds, g_ws, AggMode.MULTI_KRUM, 20, 4, &g_weights[0], h);
    SimMetrics m_tm = run_federated_training(g_ds, g_ws, AggMode.TRIMMED_MEAN, 20, 4, &g_weights[0], h);

    // Byzantine attackers must corrupt naive FedAvg while Krum, Multi-Krum & Trimmed Mean stay robust
    if (m_avg.test_acc >= m_mk.test_acc - 0.15) return 0xDEAD0002UL;
    if (m_krum.byz_selected_count != 0 || m_mk.byz_selected_count != 0) return 0xDEAD0003UL;
    if (m_mk.test_acc < 0.80 || m_tm.test_acc < 0.80) return 0xDEAD0004UL;

    h = fnv1a64_f64_quant(h, m_avg.test_loss, 10000.0);
    h = fnv1a64_f64_quant(h, m_krum.test_loss, 10000.0);
    h = fnv1a64_f64_quant(h, m_mk.test_loss, 10000.0);
    h = fnv1a64_f64_quant(h, m_tm.test_loss, 10000.0);
    h = fnv1a64_f64_quant(h, m_mk.test_acc, 10000.0);
    h = fnv1a64_f64_quant(h, m_tm.test_acc, 10000.0);
    for (uint d = 0; d < MODEL_DIM; d++) {
        h = fnv1a64_f64_quant(h, g_weights[d], 100000.0);
    }

    return h;
}
