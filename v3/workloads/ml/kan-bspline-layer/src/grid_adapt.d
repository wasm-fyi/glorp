module grid_adapt;

import types;
import bspline;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    void* memcpy(void* dst, const(void)* src, size_t n);
    float rt_dot_f32(const(float)* a, const(float)* b, size_t n);
}

private void insertionSort(float* arr, size_t n) {
    for (size_t i = 1; i < n; i++) {
        float key = arr[i];
        size_t j = i;
        while (j > 0 && arr[j - 1] > key) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

private void solveLinearRegularized(float* a, float* b, float* x_out, size_t n) {
    // Gaussian elimination with partial pivoting on symmetric PD (A^T A + lambda I)
    for (size_t k = 0; k < n; k++) {
        size_t piv = k;
        float best = (a[k * n + k] >= 0.0f) ? a[k * n + k] : -a[k * n + k];
        for (size_t r = k + 1; r < n; r++) {
            float v = (a[r * n + k] >= 0.0f) ? a[r * n + k] : -a[r * n + k];
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (piv != k) {
            for (size_t c = k; c < n; c++) {
                float tmp = a[k * n + c];
                a[k * n + c] = a[piv * n + c];
                a[piv * n + c] = tmp;
            }
            float bt = b[k];
            b[k] = b[piv];
            b[piv] = bt;
        }
        float diag = a[k * n + k];
        if (diag > -1e-9f && diag < 1e-9f) diag = 1e-9f;
        for (size_t r = k + 1; r < n; r++) {
            float factor = a[r * n + k] / diag;
            for (size_t c = k; c < n; c++) {
                a[r * n + c] -= factor * a[k * n + c];
            }
            b[r] -= factor * b[k];
        }
    }
    for (size_t step = 0; step < n; step++) {
        size_t i = n - 1 - step;
        float sum = b[i];
        for (size_t c = i + 1; c < n; c++) {
            sum -= a[i * n + c] * x_out[c];
        }
        float diag = a[i * n + i];
        if (diag > -1e-9f && diag < 1e-9f) diag = 1e-9f;
        x_out[i] = sum / diag;
    }
}

/// Adapts a KAN layer's knot grids from `layer.grid_intervals` to `new_g` using
/// sorted activation quantiles blended with uniform spacing, then refits spline
/// coefficients via regularized least squares to preserve edge functions.
void adaptKanGrid(ref KanLayer layer, const(float)* x_batch, size_t batch_size,
                  size_t new_g, ref KanWorkspace ws) {
    size_t old_g = layer.grid_intervals;
    size_t old_nb = layer.num_basis;
    size_t new_nb = new_g + SPLINE_ORDER;
    size_t new_nk = new_g + 2 * SPLINE_ORDER + 1;

    float[BATCH_SIZE * MAX_BASIS] old_bas;
    float[BATCH_SIZE * MAX_BASIS] new_bas;
    float[BATCH_SIZE] target_vals;

    for (size_t i = 0; i < layer.in_dim; i++) {
        for (size_t b = 0; b < batch_size; b++) {
            ws.col_vals[b] = x_batch[b * layer.in_dim + i];
        }
        insertionSort(ws.col_vals.ptr, batch_size);

        float lo = ws.col_vals[0] - 0.05f;
        float hi = ws.col_vals[batch_size - 1] + 0.05f;
        if (hi - lo < 0.25f) {
            lo -= 0.25f;
            hi += 0.25f;
        }
        float h = (hi - lo) / cast(float)new_g;

        // Build interior knots blending 70% uniform + 30% empirical quantiles
        for (size_t k = 0; k <= new_g; k++) {
            float u_k = lo + cast(float)k * h;
            size_t q_idx = (k * (batch_size - 1)) / new_g;
            float q_k = ws.col_vals[q_idx];
            ws.tmp_knots[SPLINE_ORDER + k] = 0.7f * u_k + 0.3f * q_k;
        }
        // Monotone safety clamp and boundary extension
        for (size_t k = 1; k <= new_g; k++) {
            if (ws.tmp_knots[SPLINE_ORDER + k] <= ws.tmp_knots[SPLINE_ORDER + k - 1] + 1e-4f) {
                ws.tmp_knots[SPLINE_ORDER + k] = ws.tmp_knots[SPLINE_ORDER + k - 1] + 1e-4f;
            }
        }
        for (size_t p = 0; p < SPLINE_ORDER; p++) {
            size_t rev = SPLINE_ORDER - 1 - p;
            ws.tmp_knots[rev] = ws.tmp_knots[rev + 1] - h;
            ws.tmp_knots[SPLINE_ORDER + new_g + 1 + p] = ws.tmp_knots[SPLINE_ORDER + new_g + p] + h;
        }

        // Pre-evaluate old and new basis across batch for edge i
        const(float)* old_knots = &layer.knots[i * MAX_KNOTS];
        for (size_t b = 0; b < batch_size; b++) {
            float x = x_batch[b * layer.in_dim + i];
            evalBsplineBasis(old_knots, old_g, x, &old_bas[b * MAX_BASIS]);
            evalBsplineBasis(ws.tmp_knots.ptr, new_g, x, &new_bas[b * MAX_BASIS]);
        }

        // Form A^T A + lambda * I for new basis
        memset(ws.ata.ptr, 0, new_nb * new_nb * float.sizeof);
        for (size_t r = 0; r < new_nb; r++) {
            for (size_t c = r; c < new_nb; c++) {
                float s = 0.0f;
                for (size_t b = 0; b < batch_size; b++) {
                    s += new_bas[b * MAX_BASIS + r] * new_bas[b * MAX_BASIS + c];
                }
                if (r == c) s += 1e-3f;
                ws.ata[r * new_nb + c] = s;
                ws.ata[c * new_nb + r] = s;
            }
        }

        // Refit every output edge (j, i) against old spline evaluations
        float[MAX_BASIS * MAX_BASIS] ata_copy;
        for (size_t j = 0; j < layer.out_dim; j++) {
            size_t edge = j * MAX_DIM + i;
            float* c_ptr = &layer.coeff[edge * MAX_BASIS];
            for (size_t b = 0; b < batch_size; b++) {
                target_vals[b] = rt_dot_f32(&old_bas[b * MAX_BASIS], c_ptr, old_nb);
            }
            for (size_t r = 0; r < new_nb; r++) {
                float s = 0.0f;
                for (size_t b = 0; b < batch_size; b++) {
                    s += new_bas[b * MAX_BASIS + r] * target_vals[b];
                }
                ws.atb[r] = s;
            }
            memcpy(ata_copy.ptr, ws.ata.ptr, new_nb * new_nb * float.sizeof);
            solveLinearRegularized(ata_copy.ptr, ws.atb.ptr, ws.ls_sol.ptr, new_nb);
            memcpy(c_ptr, ws.ls_sol.ptr, new_nb * float.sizeof);
        }

        memcpy(&layer.knots[i * MAX_KNOTS], ws.tmp_knots.ptr, new_nk * float.sizeof);
    }

    layer.grid_intervals = new_g;
    layer.num_basis = new_nb;
    layer.num_knots = new_nk;
}
