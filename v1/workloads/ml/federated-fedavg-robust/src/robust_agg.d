module robust_agg;

import datasets;

@nogc nothrow:

struct AggWorkspace {
    double[NUM_CLIENTS * MODEL_DIM] client_updates;
    double[NUM_CLIENTS * NUM_CLIENTS] dist2_matrix;
    double[NUM_CLIENTS] row_dists;
    double[NUM_CLIENTS] krum_scores;
    uint[NUM_CLIENTS] sorted_idx;
    double[NUM_CLIENTS] coord_vals;
}

private void sort_doubles(double* arr, uint n) {
    for (uint i = 1; i < n; i++) {
        double key = arr[i];
        int j = cast(int)i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

void aggregate_fedavg(ref const AggWorkspace ws, uint k_clients, double* out_update) {
    double inv_k = 1.0 / cast(double)k_clients;
    for (uint d = 0; d < MODEL_DIM; d++) {
        double s = 0.0;
        for (uint i = 0; i < k_clients; i++) {
            s += ws.client_updates[i * MODEL_DIM + d];
        }
        out_update[d] = s * inv_k;
    }
}

/// Computes full K x K pairwise squared L2 distance matrix and Krum scores:
/// score(i) = sum of smallest (K - f - 2) distances from client i to other clients.
void compute_krum_scores(ref AggWorkspace ws, uint k_clients, uint f_byz) {
    for (uint i = 0; i < k_clients; i++) {
        ws.dist2_matrix[i * NUM_CLIENTS + i] = 0.0;
        for (uint j = i + 1; j < k_clients; j++) {
            double d2 = 0.0;
            const(double)* gi = &ws.client_updates[i * MODEL_DIM];
            const(double)* gj = &ws.client_updates[j * MODEL_DIM];
            for (uint d = 0; d < MODEL_DIM; d++) {
                double diff = gi[d] - gj[d];
                d2 += diff * diff;
            }
            ws.dist2_matrix[i * NUM_CLIENTS + j] = d2;
            ws.dist2_matrix[j * NUM_CLIENTS + i] = d2;
        }
    }

    uint m_nbrs = k_clients - f_byz - 2;
    for (uint i = 0; i < k_clients; i++) {
        uint cnt = 0;
        for (uint j = 0; j < k_clients; j++) {
            if (j == i) continue;
            ws.row_dists[cnt++] = ws.dist2_matrix[i * NUM_CLIENTS + j];
        }
        sort_doubles(&ws.row_dists[0], cnt);
        double score = 0.0;
        for (uint r = 0; r < m_nbrs && r < cnt; r++) {
            score += ws.row_dists[r];
        }
        ws.krum_scores[i] = score;
        ws.sorted_idx[i] = i;
    }

    // Sort client indices by ascending Krum score
    for (uint i = 1; i < k_clients; i++) {
        uint key_idx = ws.sorted_idx[i];
        double key_score = ws.krum_scores[key_idx];
        int j = cast(int)i - 1;
        while (j >= 0 && ws.krum_scores[ws.sorted_idx[j]] > key_score) {
            ws.sorted_idx[j + 1] = ws.sorted_idx[j];
            j--;
        }
        ws.sorted_idx[j + 1] = key_idx;
    }
}

/// Multi-Krum: averages the top `m_select` clients with lowest Krum scores (m_select=1 -> Krum).
uint aggregate_multikrum(ref AggWorkspace ws, uint k_clients, uint f_byz, uint m_select, double* out_update) {
    compute_krum_scores(ws, k_clients, f_byz);
    if (m_select > k_clients) m_select = k_clients;
    double inv_m = 1.0 / cast(double)m_select;

    for (uint d = 0; d < MODEL_DIM; d++) {
        double s = 0.0;
        for (uint r = 0; r < m_select; r++) {
            uint cid = ws.sorted_idx[r];
            s += ws.client_updates[cid * MODEL_DIM + d];
        }
        out_update[d] = s * inv_m;
    }
    return ws.sorted_idx[0];
}

/// Coordinate-wise Trimmed Mean: discards beta smallest & beta largest values per coordinate.
void aggregate_trimmed_mean(ref AggWorkspace ws, uint k_clients, uint beta_trim, double* out_update) {
    uint kept = k_clients - 2 * beta_trim;
    double inv_kept = 1.0 / cast(double)kept;
    for (uint d = 0; d < MODEL_DIM; d++) {
        for (uint i = 0; i < k_clients; i++) {
            ws.coord_vals[i] = ws.client_updates[i * MODEL_DIM + d];
        }
        sort_doubles(&ws.coord_vals[0], k_clients);
        double s = 0.0;
        for (uint i = beta_trim; i < k_clients - beta_trim; i++) {
            s += ws.coord_vals[i];
        }
        out_update[d] = s * inv_kept;
    }
}
