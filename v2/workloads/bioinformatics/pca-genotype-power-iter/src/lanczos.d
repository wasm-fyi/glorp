module lanczos;

import core.simd;
import ldc.intrinsics;
import genotype;
import simd_linalg;

@nogc nothrow:

enum size_t TOP_K = 10;
enum size_t SUBSPACE_P = 14; // K + 4 oversampling for crisp top-10 spectral separation
enum size_t POWER_ITERS = 10;

struct PcaResult {
    float[TOP_K] eigenvalues;
    float[TOP_K] explained_ratio;
    float[N_IND * TOP_K] pc_scores;   // S = U * Z * sqrt(lambda) (col-major N_IND x TOP_K)
    float[M_SNPS * TOP_K] snp_loadings; // V = W * Z / sqrt(lambda) (col-major M_SNPS x TOP_K)
}

struct PcaWorkspace {
    align(16) float4[M_VEC4] rowScratch4;
    align(16) float[N_IND * SUBSPACE_P] U;
    align(16) float[M_SNPS * SUBSPACE_P] W;
    float[SUBSPACE_P * SUBSPACE_P] B;
    float[SUBSPACE_P * SUBSPACE_P] Z;
    float[SUBSPACE_P] evals;
    align(16) float[M_SNPS] tmpVec;
}

/// Cyclic Jacobi symmetric eigensolver on P x P symmetric matrix A -> eigenvalues & eigenvectors Z
private void jacobiSymmetricEigen(
    float* A, // P x P (modified in place)
    float* Z, // P x P (column-major eigenvectors)
    float* evals,
    size_t P
) {
    for (size_t i = 0; i < P; ++i) {
        for (size_t j = 0; j < P; ++j) {
            Z[j * P + i] = (i == j) ? 1.0f : 0.0f;
        }
    }

    for (int sweep = 0; sweep < 24; ++sweep) {
        float offDiagMax = 0.0f;
        for (size_t p = 0; p < P; ++p) {
            for (size_t q = p + 1; q < P; ++q) {
                float apq = A[p * P + q];
                float absApq = (apq < 0.0f) ? -apq : apq;
                if (absApq > offDiagMax) offDiagMax = absApq;
                if (absApq < 1e-10f) continue;

                float app = A[p * P + p];
                float aqq = A[q * P + q];
                float tau = (aqq - app) / (2.0f * apq);
                float t = (tau >= 0.0f)
                    ? (1.0f / (tau + llvm_sqrt(1.0f + tau * tau)))
                    : (-1.0f / (-tau + llvm_sqrt(1.0f + tau * tau)));
                float c = 1.0f / llvm_sqrt(1.0f + t * t);
                float s = t * c;

                A[p * P + p] = app - t * apq;
                A[q * P + q] = aqq + t * apq;
                A[p * P + q] = 0.0f;
                A[q * P + p] = 0.0f;

                for (size_t r = 0; r < P; ++r) {
                    if (r == p || r == q) continue;
                    float arp = A[r * P + p];
                    float arq = A[r * P + q];
                    float nrp = c * arp - s * arq;
                    float nrq = s * arp + c * arq;
                    A[r * P + p] = nrp;
                    A[p * P + r] = nrp;
                    A[r * P + q] = nrq;
                    A[q * P + r] = nrq;
                }

                for (size_t r = 0; r < P; ++r) {
                    float zrp = Z[p * P + r];
                    float zrq = Z[q * P + r];
                    Z[p * P + r] = c * zrp - s * zrq;
                    Z[q * P + r] = s * zrp + c * zrq;
                }
            }
        }
        if (offDiagMax < 1e-7f) break;
    }

    for (size_t i = 0; i < P; ++i) {
        evals[i] = A[i * P + i];
    }

    // Sort eigenvalues and eigenvectors descending
    for (size_t i = 0; i < P; ++i) {
        size_t best = i;
        for (size_t j = i + 1; j < P; ++j) {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            float tmp = evals[i];
            evals[i] = evals[best];
            evals[best] = tmp;
            for (size_t r = 0; r < P; ++r) {
                float tz = Z[i * P + r];
                Z[i * P + r] = Z[best * P + r];
                Z[best * P + r] = tz;
            }
        }
    }

    // Canonicalize eigenvector signs (largest-magnitude component positive) for deterministic hashing
    for (size_t c = 0; c < P; ++c) {
        float* zc = Z + c * P;
        size_t maxIdx = 0;
        float maxAbs = -1.0f;
        for (size_t r = 0; r < P; ++r) {
            float av = (zc[r] < 0.0f) ? -zc[r] : zc[r];
            if (av > maxAbs) {
                maxAbs = av;
                maxIdx = r;
            }
        }
        if (zc[maxIdx] < 0.0f) {
            for (size_t r = 0; r < P; ++r) zc[r] = -zc[r];
        }
    }
}

/// Computes top-10 population-structure PCs via randomized subspace / block Lanczos iteration
void computeGenotypePCA(
    const(GenotypePanel)* gp,
    PcaWorkspace* ws,
    PcaResult* res,
    ulong seed
) {
    // 1. Initialize sample-space subspace U (N_IND x SUBSPACE_P) with deterministic sketch
    ulong rng = seed;
    for (size_t c = 0; c < SUBSPACE_P; ++c) {
        float* uc = ws.U.ptr + c * N_IND;
        for (size_t i = 0; i < N_IND; ++i) {
            ulong r = xorshift64(rng);
            float val = (cast(float)(cast(int)(r & 0xFFFF) - 32768)) / 32768.0f;
            uc[i] = val;
        }
    }
    orthonormalizeMGS2(ws.U.ptr, N_IND, SUBSPACE_P);

    // 2. Subspace power iterations: W = X^T * U, U = X * W, orthonormalize U
    for (size_t it = 0; it < POWER_ITERS; ++it) {
        matTVecBlockStd(gp, ws.U.ptr, ws.W.ptr, SUBSPACE_P, ws.rowScratch4.ptr);
        matVecBlockStd(gp, ws.W.ptr, ws.U.ptr, SUBSPACE_P, ws.rowScratch4.ptr);
        orthonormalizeMGS2(ws.U.ptr, N_IND, SUBSPACE_P);
    }

    // Final projection W = X^T * U (now U^T X X^T U = W^T W)
    matTVecBlockStd(gp, ws.U.ptr, ws.W.ptr, SUBSPACE_P, ws.rowScratch4.ptr);

    // 3. Form P x P Rayleigh-Ritz Gram matrix B = W^T * W
    for (size_t a = 0; a < SUBSPACE_P; ++a) {
        for (size_t b = a; b < SUBSPACE_P; ++b) {
            float d = dotSimd(ws.W.ptr + a * M_SNPS, ws.W.ptr + b * M_SNPS, M_SNPS);
            ws.B[a * SUBSPACE_P + b] = d;
            ws.B[b * SUBSPACE_P + a] = d;
        }
    }

    // 4. Solve exact P x P symmetric eigenproblem via Jacobi
    jacobiSymmetricEigen(ws.B.ptr, ws.Z.ptr, ws.evals.ptr, SUBSPACE_P);

    // Total trace estimate of standardized X^T X (~ total variance = sum_i ||X_i||^2)
    float totalVar = 0.0f;
    for (size_t i = 0; i < N_IND; ++i) {
        unpackAndStandardizeRow(gp, i, ws.rowScratch4.ptr);
        const(float)* rowF = cast(const(float)*)ws.rowScratch4.ptr;
        totalVar += dotSimd(rowF, rowF, M_SNPS);
    }

    // 5. Extract top-10 eigenvalues, PC scores S_k, and SNP loadings V_k
    for (size_t k = 0; k < TOP_K; ++k) {
        float lam = ws.evals[k];
        if (lam < 1e-6f) lam = 1e-6f;
        res.eigenvalues[k] = lam;
        res.explained_ratio[k] = lam / (totalVar + 1e-9f);

        float invSqrtLam = 1.0f / llvm_sqrt(lam);
        float sqrtLam = llvm_sqrt(lam);

        float* sk = res.pc_scores.ptr + k * N_IND;
        float* vk = res.snp_loadings.ptr + k * M_SNPS;
        for (size_t i = 0; i < N_IND; ++i) sk[i] = 0.0f;
        for (size_t j = 0; j < M_SNPS; ++j) vk[j] = 0.0f;

        for (size_t c = 0; c < SUBSPACE_P; ++c) {
            float zck = ws.Z[k * SUBSPACE_P + c];
            axpySimd(sk, ws.U.ptr + c * N_IND, zck * sqrtLam, N_IND);
            axpySimd(vk, ws.W.ptr + c * M_SNPS, zck * invSqrtLam, M_SNPS);
        }

        // Canonicalize sign of loading/score pair by largest-magnitude sample score
        size_t maxI = 0;
        float maxS = -1.0f;
        for (size_t i = 0; i < N_IND; ++i) {
            float av = (sk[i] < 0.0f) ? -sk[i] : sk[i];
            if (av > maxS) {
                maxS = av;
                maxI = i;
            }
        }
        if (sk[maxI] < 0.0f) {
            scaleSimd(sk, -1.0f, N_IND);
            scaleSimd(vk, -1.0f, M_SNPS);
        }
    }
}
