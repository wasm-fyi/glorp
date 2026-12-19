module gmm;

import types;

nothrow @nogc:

enum int K_COMP = 5;

struct GaussianComp {
    float[3] mean = 0.0f;
    float[9] cov = 0.0f;
    float[9] invCov = 0.0f;
    float det = 0.0f;
    float weight = 0.0f;
    float logPrefix = 0.0f; // 0.5*log(det) - log(weight)
    int count = 0;
}

struct GMM5 {
    GaussianComp[K_COMP] comps;
    int totalCount;
}

// Compute 3x3 determinant and analytic cofactor inverse with Tikhonov regularization
void invertCov3x3(ref GaussianComp c) {
    // Regularize diagonal to guarantee positive definiteness even for low-variance patches
    enum float EPS = 1.0e-2f;
    float a = c.cov[0] + EPS;
    float b = c.cov[1];
    float d = c.cov[2];
    float e = c.cov[4] + EPS;
    float f = c.cov[5];
    float i = c.cov[8] + EPS;

    // Symmetric matrix: [a b d; b e f; d f i]
    float c00 = e * i - f * f;
    float c01 = -(b * i - f * d);
    float c02 = b * f - e * d;
    float c11 = a * i - d * d;
    float c12 = -(a * f - b * d);
    float c22 = a * e - b * b;

    float det = a * c00 + b * c01 + d * c02;
    if (det <= 1.0e-8f) {
        // Fallback to stronger diagonal regularization
        a += 1.0f;
        e += 1.0f;
        i += 1.0f;
        c00 = e * i;
        c11 = a * i;
        c22 = a * e;
        c01 = 0.0f;
        c02 = 0.0f;
        c12 = 0.0f;
        det = a * e * i;
    }

    float invDet = 1.0f / det;
    c.det = det;
    c.invCov[0] = c00 * invDet;
    c.invCov[1] = c01 * invDet;
    c.invCov[2] = c02 * invDet;
    c.invCov[3] = c01 * invDet;
    c.invCov[4] = c11 * invDet;
    c.invCov[5] = c12 * invDet;
    c.invCov[6] = c02 * invDet;
    c.invCov[7] = c12 * invDet;
    c.invCov[8] = c22 * invDet;
}

// Power iteration for largest eigenvalue and unit eigenvector of symmetric 3x3 covariance matrix
float principalEigen3x3(const ref float[9] cov, ref float[3] eigVec) {
    float vx = 0.57735027f;
    float vy = 0.57735027f;
    float vz = 0.57735027f;
    float eigVal = 0.0f;

    for (int iter = 0; iter < 12; ++iter) {
        float nx = cov[0] * vx + cov[1] * vy + cov[2] * vz;
        float ny = cov[3] * vx + cov[4] * vy + cov[5] * vz;
        float nz = cov[6] * vx + cov[7] * vy + cov[8] * vz;
        float norm = sqrtF(nx * nx + ny * ny + nz * nz);
        if (norm < 1.0e-12f) {
            eigVec[0] = 1.0f;
            eigVec[1] = 0.0f;
            eigVec[2] = 0.0f;
            return 0.0f;
        }
        eigVal = norm;
        float invN = 1.0f / norm;
        vx = nx * invN;
        vy = ny * invN;
        vz = nz * invN;
    }
    eigVec[0] = vx;
    eigVec[1] = vy;
    eigVec[2] = vz;
    return eigVal;
}

// Compute cluster statistics (mean, 3x3 covariance, count) for pixels matching `targetLabel` and `clusterId`
void fitSingleCluster(
    const ref RGB[N_PIX] pixels,
    const ref ubyte[N_PIX] trimap,
    const ref ubyte[N_PIX] compIdx,
    bool isFg,
    int k,
    ref GaussianComp comp
) {
    double sr = 0.0, sg = 0.0, sb = 0.0;
    int cnt = 0;

    for (int i = 0; i < N_PIX; ++i) {
        bool matchFg = (trimap[i] == TRIMAP_SURE_FG || trimap[i] == TRIMAP_PROB_FG);
        if (matchFg == isFg && compIdx[i] == cast(ubyte)k) {
            sr += pixels[i].r;
            sg += pixels[i].g;
            sb += pixels[i].b;
            ++cnt;
        }
    }

    comp.count = cnt;
    if (cnt == 0) {
        comp.mean[0] = 128.0f;
        comp.mean[1] = 128.0f;
        comp.mean[2] = 128.0f;
        for (int j = 0; j < 9; ++j) comp.cov[j] = 0.0f;
        comp.cov[0] = 100.0f;
        comp.cov[4] = 100.0f;
        comp.cov[8] = 100.0f;
        invertCov3x3(comp);
        return;
    }

    float invN = cast(float)(1.0 / cast(double)cnt);
    float mr = cast(float)sr * invN;
    float mg = cast(float)sg * invN;
    float mb = cast(float)sb * invN;
    comp.mean[0] = mr;
    comp.mean[1] = mg;
    comp.mean[2] = mb;

    double c00 = 0.0, c01 = 0.0, c02 = 0.0;
    double c11 = 0.0, c12 = 0.0, c22 = 0.0;
    for (int i = 0; i < N_PIX; ++i) {
        bool matchFg = (trimap[i] == TRIMAP_SURE_FG || trimap[i] == TRIMAP_PROB_FG);
        if (matchFg == isFg && compIdx[i] == cast(ubyte)k) {
            float dr = pixels[i].r - mr;
            float dg = pixels[i].g - mg;
            float db = pixels[i].b - mb;
            c00 += dr * dr;
            c01 += dr * dg;
            c02 += dr * db;
            c11 += dg * dg;
            c12 += dg * db;
            c22 += db * db;
        }
    }

    comp.cov[0] = cast(float)c00 * invN;
    comp.cov[1] = cast(float)c01 * invN;
    comp.cov[2] = cast(float)c02 * invN;
    comp.cov[3] = comp.cov[1];
    comp.cov[4] = cast(float)c11 * invN;
    comp.cov[5] = cast(float)c12 * invN;
    comp.cov[6] = comp.cov[2];
    comp.cov[7] = comp.cov[5];
    comp.cov[8] = cast(float)c22 * invN;

    invertCov3x3(comp);
}

void finalizeWeights(ref GMM5 gmm) {
    int total = 0;
    for (int k = 0; k < K_COMP; ++k) total += gmm.comps[k].count;
    gmm.totalCount = total;
    float invTotal = total > 0 ? (1.0f / cast(float)total) : 0.2f;
    for (int k = 0; k < K_COMP; ++k) {
        float w = cast(float)gmm.comps[k].count * invTotal;
        if (w < 1.0e-5f) w = 1.0e-5f;
        gmm.comps[k].weight = w;
        gmm.comps[k].logPrefix = 0.5f * logF(gmm.comps[k].det) - logF(w);
    }
}

// Orchard-Bouman hierarchical binary split initialization (1 -> K_COMP = 5 clusters)
void initGMMOrchardBouman(
    const ref RGB[N_PIX] pixels,
    const ref ubyte[N_PIX] trimap,
    ref ubyte[N_PIX] compIdx,
    bool isFg,
    ref GMM5 gmm
) {
    // Initially assign all pixels of this class (FG or BG) to cluster 0
    for (int i = 0; i < N_PIX; ++i) {
        bool matchFg = (trimap[i] == TRIMAP_SURE_FG || trimap[i] == TRIMAP_PROB_FG);
        if (matchFg == isFg) {
            compIdx[i] = 0;
        }
    }

    fitSingleCluster(pixels, trimap, compIdx, isFg, 0, gmm.comps[0]);

    for (int numC = 1; numC < K_COMP; ++numC) {
        // Pick cluster with largest principal eigenvalue (largest spread)
        int splitIdx = 0;
        float bestEigVal = -1.0f;
        float[3] bestEigVec = [1.0f, 0.0f, 0.0f];

        for (int k = 0; k < numC; ++k) {
            if (gmm.comps[k].count < 2) continue;
            float[3] ev;
            float val = principalEigen3x3(gmm.comps[k].cov, ev);
            if (val > bestEigVal) {
                bestEigVal = val;
                splitIdx = k;
                bestEigVec = ev;
            }
        }

        // Split cluster `splitIdx` along hyperplane perpendicular to `bestEigVec` through its mean
        float mr = gmm.comps[splitIdx].mean[0];
        float mg = gmm.comps[splitIdx].mean[1];
        float mb = gmm.comps[splitIdx].mean[2];
        float thresh = mr * bestEigVec[0] + mg * bestEigVec[1] + mb * bestEigVec[2];

        for (int i = 0; i < N_PIX; ++i) {
            bool matchFg = (trimap[i] == TRIMAP_SURE_FG || trimap[i] == TRIMAP_PROB_FG);
            if (matchFg == isFg && compIdx[i] == cast(ubyte)splitIdx) {
                float proj = pixels[i].r * bestEigVec[0] + pixels[i].g * bestEigVec[1] + pixels[i].b * bestEigVec[2];
                if (proj > thresh) {
                    compIdx[i] = cast(ubyte)numC;
                }
            }
        }

        fitSingleCluster(pixels, trimap, compIdx, isFg, splitIdx, gmm.comps[splitIdx]);
        fitSingleCluster(pixels, trimap, compIdx, isFg, numC, gmm.comps[numC]);
    }

    finalizeWeights(gmm);
}

// M-step: re-estimate all 5 GMM components from current pixel assignments
void learnGMMFromAssignments(
    const ref RGB[N_PIX] pixels,
    const ref ubyte[N_PIX] trimap,
    const ref ubyte[N_PIX] compIdx,
    bool isFg,
    ref GMM5 gmm
) {
    for (int k = 0; k < K_COMP; ++k) {
        fitSingleCluster(pixels, trimap, compIdx, isFg, k, gmm.comps[k]);
    }
    finalizeWeights(gmm);
}

// SIMD128 (f32x4) batch evaluation of quadratic Mahalanobis distance for 4 pixels against one Gaussian component
pragma(inline, true)
Float4 mahalanobisBatch4(const ref GaussianComp c, Float4 r, Float4 g, Float4 b) {
    Float4 mr = c.mean[0];
    Float4 mg = c.mean[1];
    Float4 mb = c.mean[2];

    Float4 dr = r - mr;
    Float4 dg = g - mg;
    Float4 db = b - mb;

    Float4 i00 = c.invCov[0];
    Float4 i01 = c.invCov[1];
    Float4 i02 = c.invCov[2];
    Float4 i11 = c.invCov[4];
    Float4 i12 = c.invCov[5];
    Float4 i22 = c.invCov[8];

    Float4 two = 2.0f;
    return dr * dr * i00 + dg * dg * i11 + db * db * i22
         + two * (dr * dg * i01 + dr * db * i02 + dg * db * i12);
}

// Evaluate total GMM negative log-likelihood -log(sum_k pi_k * N(x | mu_k, Sigma_k)) for 4 pixels in parallel using SIMD128
// and also record best component index for each pixel!
void evaluateGMMLikelihoodBatch4(
    const ref GMM5 gmm,
    const ref RGB[N_PIX] pixels,
    int baseIdx,
    ref float[4] nllOut,
    ref ubyte[4] bestCompOut
) {
    Float4 r = 0.0f;
    Float4 g = 0.0f;
    Float4 b = 0.0f;
    static foreach (lane; 0 .. 4) {
        r[lane] = pixels[baseIdx + lane].r;
        g[lane] = pixels[baseIdx + lane].g;
        b[lane] = pixels[baseIdx + lane].b;
    }

    float[4] minNll = [1.0e30f, 1.0e30f, 1.0e30f, 1.0e30f];
    float[4] sumProb = [0.0f, 0.0f, 0.0f, 0.0f];
    bestCompOut[0] = 0; bestCompOut[1] = 0; bestCompOut[2] = 0; bestCompOut[3] = 0;

    Float4 half = 0.5f;
    for (int k = 0; k < K_COMP; ++k) {
        if (gmm.comps[k].count == 0) continue;
        Float4 maha = mahalanobisBatch4(gmm.comps[k], r, g, b);
        Float4 lp = gmm.comps[k].logPrefix;
        Float4 nllVec = lp + half * maha;

        static foreach (lane; 0 .. 4) {
            {
                float v = nllVec[lane];
                if (v < minNll[lane]) {
                    minNll[lane] = v;
                    bestCompOut[lane] = cast(ubyte)k;
                }
                // Accumulate mixture probability p_k = weight / sqrt(det) * exp(-0.5 * maha) = exp(-nll)
                sumProb[lane] += expF(-v);
            }
        }
    }

    static foreach (lane; 0 .. 4) {
        {
            if (sumProb[lane] > 1.0e-30f) {
                nllOut[lane] = -logF(sumProb[lane]);
            } else {
                nllOut[lane] = minNll[lane];
            }
            if (nllOut[lane] < 0.0f) nllOut[lane] = 0.0f;
            if (nllOut[lane] > 500.0f) nllOut[lane] = 500.0f;
        }
    }
}

// Assign each pixel to its highest-probability component in its current (FG or BG) GMM
void assignGMMComponents(
    const ref RGB[N_PIX] pixels,
    const ref ubyte[N_PIX] trimap,
    const ref GMM5 fgGmm,
    const ref GMM5 bgGmm,
    ref ubyte[N_PIX] compIdx
) {
    for (int i = 0; i < N_PIX; i += 4) {
        float[4] fgNll, bgNll;
        ubyte[4] fgBest, bgBest;
        evaluateGMMLikelihoodBatch4(fgGmm, pixels, i, fgNll, fgBest);
        evaluateGMMLikelihoodBatch4(bgGmm, pixels, i, bgNll, bgBest);

        static foreach (lane; 0 .. 4) {
            {
                int p = i + lane;
                bool isFg = (trimap[p] == TRIMAP_SURE_FG || trimap[p] == TRIMAP_PROB_FG);
                compIdx[p] = isFg ? fgBest[lane] : bgBest[lane];
            }
        }
    }
}
