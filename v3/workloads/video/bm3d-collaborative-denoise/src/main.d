module main;

import types;
import scene;
import stage1_hard;
import stage2_wiener;
import metrics;

extern (C) @nogc nothrow:

export ulong benchmark() {
    VideoWorkspace* ws = &gWork;

    // 1. Synthesize deterministic 3-frame noisy test video sequence
    generateTestSequence(ws);

    // 2. Stage 1: 3D collaborative Haar hard-thresholding -> Basic Estimate
    const ulong s1Retained = runStage1HardThreshold(ws);

    // 3. Stage 2: Empirical Wiener 3D collaborative filtering -> Final Estimate
    const ulong s2Matched = runStage2Wiener(ws);

    // 4. Evaluate denoising MSE improvements and return deterministic u64 checksum
    const DenoiseReport rep = evaluateAndHash(ws, s1Retained, s2Matched);
    return rep.digest;
}
