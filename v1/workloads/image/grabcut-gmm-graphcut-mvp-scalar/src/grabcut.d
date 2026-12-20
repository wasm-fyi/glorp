module grabcut;

import types;
import gmm;
import graphcut;

nothrow @nogc:

// Persistent static workspace (fully reset at start of each runGrabCut call -> zero heap allocs & 100% idempotent)
private __gshared BKGraph g_graph;
private __gshared GMM5 g_fgGmm;
private __gshared GMM5 g_bgGmm;
private __gshared ubyte[N_PIX] g_trimap;
private __gshared ubyte[N_PIX] g_compIdx;
private __gshared float[N_PIX] g_wRight = 0.0f;
private __gshared float[N_PIX] g_wDown = 0.0f;
private __gshared float[N_PIX] g_wDownRight = 0.0f;
private __gshared float[N_PIX] g_wDownLeft = 0.0f;
private __gshared float[N_PIX] g_fgNll = 0.0f;
private __gshared float[N_PIX] g_bgNll = 0.0f;

pragma(inline, true)
float colorDistSq(const ref RGB a, const ref RGB b) {
    float dr = a.r - b.r;
    float dg = a.g - b.g;
    float db = a.b - b.b;
    return dr * dr + dg * dg + db * db;
}

// Compute GrabCut smoothness parameter beta = 1 / (2 * E[||z_m - z_n||^2]) over 8-connected neighbors
float computeBeta(const ref RGB[N_PIX] pixels) {
    double sumSq = 0.0;
    int pairs = 0;

    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            int p = y * IMG_W + x;
            if (x + 1 < IMG_W) {
                sumSq += cast(double)colorDistSq(pixels[p], pixels[p + 1]);
                ++pairs;
            }
            if (y + 1 < IMG_H) {
                sumSq += cast(double)colorDistSq(pixels[p], pixels[p + IMG_W]);
                ++pairs;
            }
            if (x + 1 < IMG_W && y + 1 < IMG_H) {
                sumSq += cast(double)colorDistSq(pixels[p], pixels[p + IMG_W + 1]);
                ++pairs;
            }
            if (x > 0 && y + 1 < IMG_H) {
                sumSq += cast(double)colorDistSq(pixels[p], pixels[p + IMG_W - 1]);
                ++pairs;
            }
        }
    }

    if (sumSq <= 1.0e-6) return 0.0f;
    return cast(float)(1.0 / (2.0 * (sumSq / cast(double)pairs)));
}

void precomputeNLinks(const ref RGB[N_PIX] pixels, float gamma, float beta) {
    enum float INV_SQRT2 = 0.70710678f;
    float diagGamma = gamma * INV_SQRT2;

    for (int i = 0; i < N_PIX; ++i) {
        g_wRight[i] = 0.0f;
        g_wDown[i] = 0.0f;
        g_wDownRight[i] = 0.0f;
        g_wDownLeft[i] = 0.0f;
    }

    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            int p = y * IMG_W + x;
            if (x + 1 < IMG_W) {
                g_wRight[p] = gamma * expF(-beta * colorDistSq(pixels[p], pixels[p + 1]));
            }
            if (y + 1 < IMG_H) {
                g_wDown[p] = gamma * expF(-beta * colorDistSq(pixels[p], pixels[p + IMG_W]));
            }
            if (x + 1 < IMG_W && y + 1 < IMG_H) {
                g_wDownRight[p] = diagGamma * expF(-beta * colorDistSq(pixels[p], pixels[p + IMG_W + 1]));
            }
            if (x > 0 && y + 1 < IMG_H) {
                g_wDownLeft[p] = diagGamma * expF(-beta * colorDistSq(pixels[p], pixels[p + IMG_W - 1]));
            }
        }
    }
}

void runGrabCut(const ref Scene sc, int maxIters, ref GrabCutResult res, ref ulong gmmHash) {
    enum float GAMMA = 50.0f;
    enum float LAMBDA_HARD = 9.0f * GAMMA + 1.0f;

    // 1. Initialize trimap from user bounding box
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            int p = y * IMG_W + x;
            bool inside = (x >= sc.initBox.x0 && x < sc.initBox.x1 &&
                           y >= sc.initBox.y0 && y < sc.initBox.y1);
            g_trimap[p] = inside ? TRIMAP_PROB_FG : TRIMAP_SURE_BG;
            g_compIdx[p] = 0;
        }
    }

    // 2. Contrast-sensitive pairwise smoothness weights
    float beta = computeBeta(sc.pixels);
    precomputeNLinks(sc.pixels, GAMMA, beta);

    // 3. Orchard-Bouman 5-component 3D covariance GMM initialization for FG and BG
    initGMMOrchardBouman(sc.pixels, g_trimap, g_compIdx, true, g_fgGmm);
    initGMMOrchardBouman(sc.pixels, g_trimap, g_compIdx, false, g_bgGmm);

    double lastFlow = 0.0;
    uint itersRun = 0;

    // 4. Iterative GrabCut EM + Boykov-Kolmogorov min-cut
    for (int iter = 0; iter < maxIters; ++iter) {
        ++itersRun;

        // Step A: Assign each pixel to its best component in FG or BG GMM (SIMD128)
        assignGMMComponents(sc.pixels, g_trimap, g_fgGmm, g_bgGmm, g_compIdx);

        // Step B: Re-estimate 5-component 3D covariance GMM parameters (M-step)
        learnGMMFromAssignments(sc.pixels, g_trimap, g_compIdx, true, g_fgGmm);
        learnGMMFromAssignments(sc.pixels, g_trimap, g_compIdx, false, g_bgGmm);

        // Step C: Build 8-connected s-t flow graph
        g_graph.reset();

        // Compute unary data terms (T-links) in 4-pixel SIMD128 batches
        for (int i = 0; i < N_PIX; i += 4) {
            float[4] fgN, bgN;
            ubyte[4] fgC, bgC;
            evaluateGMMLikelihoodBatch4(g_fgGmm, sc.pixels, i, fgN, fgC);
            evaluateGMMLikelihoodBatch4(g_bgGmm, sc.pixels, i, bgN, bgC);

            static foreach (lane; 0 .. 4) {
                {
                    int p = i + lane;
                    g_fgNll[p] = fgN[lane];
                    g_bgNll[p] = bgN[lane];

                    ubyte cls = g_trimap[p];
                    if (cls == TRIMAP_SURE_BG) {
                        g_graph.addTermWeights(p, 0.0f, LAMBDA_HARD);
                    } else if (cls == TRIMAP_SURE_FG) {
                        g_graph.addTermWeights(p, LAMBDA_HARD, 0.0f);
                    } else {
                        // S = Foreground, T = Background:
                        // Cutting S->p (making p BG) costs bgNll; cutting p->T (making p FG) costs fgNll
                        g_graph.addTermWeights(p, bgN[lane], fgN[lane]);
                    }
                }
            }
        }

        // Add 8-connected N-links
        for (int y = 0; y < IMG_H; ++y) {
            for (int x = 0; x < IMG_W; ++x) {
                int p = y * IMG_W + x;
                if (x + 1 < IMG_W) g_graph.addEdge(p, p + 1, g_wRight[p]);
                if (y + 1 < IMG_H) g_graph.addEdge(p, p + IMG_W, g_wDown[p]);
                if (x + 1 < IMG_W && y + 1 < IMG_H) g_graph.addEdge(p, p + IMG_W + 1, g_wDownRight[p]);
                if (x > 0 && y + 1 < IMG_H) g_graph.addEdge(p, p + IMG_W - 1, g_wDownLeft[p]);
            }
        }

        // Step D: Solve exact min-cut via Boykov-Kolmogorov augmenting paths
        lastFlow = g_graph.maxFlow();

        // Step E: Update ProbFG / ProbBG mask from S/T cut
        int flipped = 0;
        for (int i = 0; i < N_PIX; ++i) {
            if (g_trimap[i] == TRIMAP_PROB_FG || g_trimap[i] == TRIMAP_PROB_BG) {
                ubyte nextCls = g_graph.inSourceSet(i) ? TRIMAP_PROB_FG : TRIMAP_PROB_BG;
                if (nextCls != g_trimap[i]) {
                    g_trimap[i] = nextCls;
                    ++flipped;
                }
            }
        }
        if (flipped == 0 && iter >= 2) break;
    }

    // 5. Extract final segmentation mask, Gibbs energy, and IoU vs ground truth
    uint fgCnt = 0;
    uint inter = 0;
    uint uni = 0;
    double energy = 0.0;

    for (int i = 0; i < N_PIX; ++i) {
        ubyte m = (g_trimap[i] == TRIMAP_SURE_FG || g_trimap[i] == TRIMAP_PROB_FG) ? 1 : 0;
        res.mask[i] = m;
        fgCnt += m;
        if (m && sc.gtMask[i]) ++inter;
        if (m || sc.gtMask[i]) ++uni;
        energy += cast(double)(m ? g_fgNll[i] : g_bgNll[i]);
    }

    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            int p = y * IMG_W + x;
            ubyte m = res.mask[p];
            if (x + 1 < IMG_W && m != res.mask[p + 1]) energy += cast(double)g_wRight[p];
            if (y + 1 < IMG_H && m != res.mask[p + IMG_W]) energy += cast(double)g_wDown[p];
            if (x + 1 < IMG_W && y + 1 < IMG_H && m != res.mask[p + IMG_W + 1]) energy += cast(double)g_wDownRight[p];
            if (x > 0 && y + 1 < IMG_H && m != res.mask[p + IMG_W - 1]) energy += cast(double)g_wDownLeft[p];
        }
    }

    res.finalFlow = lastFlow;
    res.gibbsEnergy = energy;
    res.fgPixels = fgCnt;
    res.iterationsRun = itersRun;
    res.iouQ12 = uni > 0 ? cast(uint)((cast(ulong)inter * 4096UL) / cast(ulong)uni) : 0u;

    // Fold converged GMM means & component counts into caller's digest
    for (int k = 0; k < K_COMP; ++k) {
        gmmHash = fnv1a64U64(gmmHash, cast(ulong)g_fgGmm.comps[k].count);
        gmmHash = fnv1a64U64(gmmHash, cast(ulong)cast(int)(g_fgGmm.comps[k].mean[0] * 16.0f));
        gmmHash = fnv1a64U64(gmmHash, cast(ulong)g_bgGmm.comps[k].count);
        gmmHash = fnv1a64U64(gmmHash, cast(ulong)cast(int)(g_bgGmm.comps[k].mean[2] * 16.0f));
    }
}
