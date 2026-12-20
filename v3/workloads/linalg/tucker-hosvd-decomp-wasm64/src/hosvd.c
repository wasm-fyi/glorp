#include "hosvd.h"
#include "svd.h"
#include "glorp_shim.h"
#include <string.h>

TuckerDecomp st_hosvd_fixed_rank(const Tensor *x, const size_t *target_ranks) {
    TuckerDecomp res;
    res.discarded_sq = 0.0;
    res.max_ortho_err = 0.0;
    for (size_t i = 0; i < TENSOR_MAX_DIMS; i++) {
        res.factors[i] = NULL;
        res.orig_dims[i] = (i < x->ndim) ? x->dims[i] : 1;
        res.ranks[i] = (i < x->ndim) ? target_ranks[i] : 1;
    }

    Tensor cur = tensor_clone(x);

    for (size_t mode = 0; mode < x->ndim; mode++) {
        size_t m = cur.dims[mode];
        size_t cols = cur.numel / m;
        size_t k = (m < cols) ? m : cols;
        size_t r = target_ranks[mode];
        if (r > k) r = k;
        res.ranks[mode] = r;

        double *unfolded = (double *)glorp_malloc(m * cols * sizeof(double));
        size_t u_rows = 0, u_cols = 0;
        tensor_unfold_mode(&cur, mode, unfolded, &u_rows, &u_cols);

        double *u_full = (double *)glorp_malloc(m * k * sizeof(double));
        double *sigma = (double *)glorp_malloc(k * sizeof(double));
        compute_left_svd(unfolded, u_rows, u_cols, u_full, sigma);

        for (size_t i = r; i < k; i++) {
            res.discarded_sq += sigma[i] * sigma[i];
        }

        // Extract truncated factor U^{(n)} of shape m x r
        double *u_trunc = (double *)glorp_malloc(m * r * sizeof(double));
        for (size_t row = 0; row < m; row++) {
            for (size_t col = 0; col < r; col++) {
                u_trunc[row * r + col] = u_full[row * k + col];
            }
        }
        double ortho_err = check_orthonormal(u_trunc, m, r);
        if (ortho_err > res.max_ortho_err) res.max_ortho_err = ortho_err;

        res.factors[mode] = u_trunc;

        // Contract cur <- cur x_mode U^{(n)T}
        double *u_trans = (double *)glorp_malloc(r * m * sizeof(double));
        mat_transpose(u_trunc, m, r, u_trans);
        Tensor next = tensor_ttm(&cur, mode, u_trans, r);

        glorp_free(u_trans);
        glorp_free(sigma);
        glorp_free(u_full);
        glorp_free(unfolded);
        glorp_free(cur.data);
        cur = next;
    }

    res.core = cur;
    return res;
}

Tensor tucker_reconstruct(const TuckerDecomp *tucker) {
    Tensor cur = tensor_clone(&tucker->core);
    for (size_t mode = 0; mode < tucker->core.ndim; mode++) {
        Tensor next = tensor_ttm(&cur, mode, tucker->factors[mode], tucker->orig_dims[mode]);
        glorp_free(cur.data);
        cur = next;
    }
    return cur;
}
