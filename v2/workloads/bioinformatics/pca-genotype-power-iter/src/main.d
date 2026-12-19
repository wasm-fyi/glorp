module main;

import core.simd;
import ldc.intrinsics;
import genotype;
import simd_linalg;
import lanczos;

@nogc nothrow:

align(16) __gshared GenotypePanel g_panel = void;
align(16) __gshared PcaWorkspace g_ws = void;
align(16) __gshared PcaResult g_res = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong quant(double x) {
    double s = x * 10000.0;
    long q = (s >= 0.0) ? cast(long)(s + 0.5) : cast(long)(s - 0.5);
    return cast(ulong)q;
}

extern(C) ulong benchmark() {
    buildGenotypeCohort(&g_panel, 0x5043_4132_4249_5401UL);
    computeGenotypePCA(&g_panel, &g_ws, &g_res, 0x4C41_4E43_5A4F_5302UL);

    // 1. Verify monotone descending positive eigenvalues
    for (size_t k = 0; k + 1 < TOP_K; ++k) {
        if (g_res.eigenvalues[k] <= 0.0f || g_res.eigenvalues[k] < g_res.eigenvalues[k + 1] - 1e-3f) {
            return 0xDEAD_0001_0000_0000UL | k;
        }
    }

    // 2. Verify orthogonality of top-10 SNP loading vectors (V^T V = I_10)
    for (size_t a = 0; a < TOP_K; ++a) {
        for (size_t b = a; b < TOP_K; ++b) {
            float d = dotSimd(g_res.snp_loadings.ptr + a * M_SNPS, g_res.snp_loadings.ptr + b * M_SNPS, M_SNPS);
            float target = (a == b) ? 1.0f : 0.0f;
            float err = (d > target) ? (d - target) : (target - d);
            if (err > 0.02f) {
                return 0xDEAD_0002_0000_0000UL | (a << 8) | b;
            }
        }
    }

    // 3. Verify Rayleigh quotient residual ||X^T X v_k - lambda_k v_k|| / lambda_k < 0.05 for top-3 PCs
    for (size_t k = 0; k < 3; ++k) {
        const(float)* vk = g_res.snp_loadings.ptr + k * M_SNPS;
        applyGramStd(&g_panel, vk, g_ws.tmpVec.ptr, g_ws.rowScratch4.ptr);
        axpySimd(g_ws.tmpVec.ptr, vk, -g_res.eigenvalues[k], M_SNPS);
        float resNorm = llvm_sqrt(dotSimd(g_ws.tmpVec.ptr, g_ws.tmpVec.ptr, M_SNPS));
        if (resNorm / g_res.eigenvalues[k] > 0.05f) {
            return 0xDEAD_0003_0000_0000UL | k;
        }
    }

    // 4. Verify that the 4 populations separate cleanly in PC1-PC2 centroid space
    float[NUM_POPS] cent1 = 0.0f;
    float[NUM_POPS] cent2 = 0.0f;
    uint[NUM_POPS] popCnt = 0;
    for (size_t i = 0; i < N_IND; ++i) {
        size_t p = g_panel.pop_label[i];
        cent1[p] += g_res.pc_scores[0 * N_IND + i];
        cent2[p] += g_res.pc_scores[1 * N_IND + i];
        popCnt[p] += 1;
    }
    for (size_t p = 0; p < NUM_POPS; ++p) {
        cent1[p] /= cast(float)popCnt[p];
        cent2[p] /= cast(float)popCnt[p];
    }
    float minSep = 1e9f;
    for (size_t a = 0; a < NUM_POPS; ++a) {
        for (size_t b = a + 1; b < NUM_POPS; ++b) {
            float d1 = cent1[a] - cent1[b];
            float d2 = cent2[a] - cent2[b];
            float dist = llvm_sqrt(d1 * d1 + d2 * d2);
            if (dist < minSep) minSep = dist;
        }
    }
    if (minSep < 2.0f) {
        return 0xDEAD_0004_0000_0000UL | quant(minSep);
    }

    // 5. Fold top-10 eigenvalues, PC1..3 scores, and SNP loadings into deterministic checksum
    ulong h = 14695981039346656037UL;
    for (size_t k = 0; k < TOP_K; ++k) {
        h = fnv1a64(h, quant(g_res.eigenvalues[k]));
        h = fnv1a64(h, quant(g_res.explained_ratio[k] * 100.0));
    }
    for (size_t p = 0; p < NUM_POPS; ++p) {
        h = fnv1a64(h, quant(cent1[p]));
        h = fnv1a64(h, quant(cent2[p]));
    }
    for (size_t k = 0; k < 3; ++k) {
        for (size_t i = 0; i < N_IND; i += 4) {
            h = fnv1a64(h, quant(g_res.pc_scores[k * N_IND + i]));
        }
        for (size_t j = 0; j < M_SNPS; j += 8) {
            h = fnv1a64(h, quant(g_res.snp_loadings[k * M_SNPS + j]));
        }
    }
    return h;
}
