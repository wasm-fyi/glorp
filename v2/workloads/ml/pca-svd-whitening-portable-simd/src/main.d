module main;

import types;
import jacobi_eig;
import whitening;

private __gshared PcaWorkspace g_ws;

private ulong fnvMix64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

private double nextU(ref ulong rng) {
    rng += 0x9E3779B97F4A7C15UL;
    ulong z = rng;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    z ^= (z >> 31);
    return cast(double)(z & 0xFFFFUL) / 65535.0 - 0.5;
}

private void synthCorrelatedData(double* x, size_t n, size_t dim, ulong seed) {
    enum size_t LATENT = 8;
    double[LATENT * FEAT_DIM] loadings;
    ulong rng = seed;

    for (size_t k = 0; k < LATENT; k++) {
        double amp = 2.2 / (1.0 + 0.45 * cast(double)k);
        for (size_t d = 0; d < dim; d++) {
            loadings[k * dim + d] = amp * rt_sin(0.31 * cast(double)(k + 1) * cast(double)(d + 1) + 0.2 * cast(double)d);
        }
    }

    for (size_t i = 0; i < n; i++) {
        double[LATENT] z;
        for (size_t k = 0; k < LATENT; k++) {
            z[k] = rt_cos(0.17 * cast(double)(i + 1) + 0.53 * cast(double)k) + 0.75 * nextU(rng);
        }
        for (size_t d = 0; d < dim; d++) {
            double val = 0.4 * cast(double)((d % 7) - 3) + 0.12 * nextU(rng);
            for (size_t k = 0; k < LATENT; k++) {
                val += z[k] * loadings[k * dim + d];
            }
            x[i * dim + d] = val;
        }
    }
}

extern (C) export ulong benchmark() {
    memset(&g_ws, 0, PcaWorkspace.sizeof);

    synthCorrelatedData(g_ws.raw_x.ptr, N_SAMPLES, FEAT_DIM, 0x5043_415F_5A43_4131UL);

    centerAndComputeCovariance(
        g_ws.raw_x.ptr,
        g_ws.centered_x.ptr,
        g_ws.mean.ptr,
        g_ws.cov.ptr,
        N_SAMPLES,
        FEAT_DIM
    );

    symmetricJacobiEigen(
        g_ws.cov.ptr,
        g_ws.eigvecs.ptr,
        g_ws.eigvals.ptr,
        FEAT_DIM,
        14
    );

    double total_var = 0.0;
    double topk_cum = 0.0;
    computeExplainedVariance(
        g_ws.eigvals.ptr,
        g_ws.explained_var.ptr,
        FEAT_DIM,
        total_var,
        topk_cum
    );

    double recon_err = projectTopKPca(
        g_ws.centered_x.ptr,
        g_ws.eigvecs.ptr,
        g_ws.eigvecs_t.ptr,
        g_ws.pca_proj.ptr,
        N_SAMPLES,
        FEAT_DIM,
        TOP_K
    );

    double zca_id_err = applyZcaWhitening(
        g_ws.centered_x.ptr,
        g_ws.eigvecs.ptr,
        g_ws.eigvals.ptr,
        g_ws.zca_mat.ptr,
        g_ws.zca_out.ptr,
        g_ws.post_cov.ptr,
        N_SAMPLES,
        FEAT_DIM,
        1e-4
    );

    ulong digest = 14695981039346656037UL;
    digest = fnvMix64(digest, cast(ulong)rt_llround(total_var * 1000.0));
    digest = fnvMix64(digest, cast(ulong)rt_llround(topk_cum * 10000.0));
    digest = fnvMix64(digest, cast(ulong)rt_llround(recon_err * 1000.0));
    digest = fnvMix64(digest, cast(ulong)rt_llround(zca_id_err * 10000.0));

    for (size_t k = 0; k < TOP_K; k++) {
        digest = fnvMix64(digest, cast(ulong)rt_llround(g_ws.eigvals[k] * 1000.0));
        digest = fnvMix64(digest, cast(ulong)rt_llround(g_ws.explained_var[k] * 10000.0));
    }

    size_t pca_len = N_SAMPLES * TOP_K;
    for (size_t i = 0; i < pca_len; i++) {
        g_ws.q_buf[i] = cast(int)rt_llround(g_ws.pca_proj[i] * 1000.0);
    }
    digest = fnvMix64(digest, rt_xxh64(g_ws.q_buf.ptr, pca_len * int.sizeof, 0x1111UL));

    size_t zca_len = N_SAMPLES * FEAT_DIM;
    for (size_t i = 0; i < zca_len; i++) {
        g_ws.q_buf[i] = cast(int)rt_llround(g_ws.zca_out[i] * 1000.0);
    }
    digest = fnvMix64(digest, rt_xxh64(g_ws.q_buf.ptr, zca_len * int.sizeof, 0x2222UL));

    return digest;
}
