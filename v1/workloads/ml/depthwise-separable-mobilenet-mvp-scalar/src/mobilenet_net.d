module mobilenet_net;

import mobilenet_ops;

@nogc nothrow:

enum uint IMG_H = 32;
enum uint IMG_W = 32;
enum uint IMG_C = 3;
enum uint NUM_BLOCKS = 6;
enum uint NUM_CLASSES = 16;

enum uint MAX_ACT = 16 * 16 * 96; // 24,576 floats (max expansion buffer 16x16x96)
enum uint MAX_PW_W = 192 * 48;    // 9,216 floats
enum uint MAX_DW_W = 9 * 192;     // 1,728 floats

struct InvertedResidualConfig {
    uint expandRatio;
    uint cIn;
    uint cOut;
    uint stride;
}

struct MobileNetWorkspace {
    float[IMG_H * IMG_W * IMG_C] inputImg;
    float[MAX_ACT] bufA;
    float[MAX_ACT] bufB;
    float[MAX_ACT] bufExp;
    float[MAX_ACT] bufDw;
    float[MAX_PW_W] wExpand;
    float[192] bExpand;
    float[MAX_DW_W] wDepthwise;
    float[192] bDepthwise;
    float[MAX_PW_W] wProject;
    float[192] bProject;
    float[64] pooled;
    float[NUM_CLASSES] logits;
    float[NUM_CLASSES] probs;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

void fillWeights(float* dst, uint count, ulong seed, float scale) {
    ulong rng = seed;
    for (uint i = 0; i < count; i++) {
        ulong z = splitmix64(&rng);
        short sv = cast(short)((z >> 48) & 0xFFFF);
        dst[i] = (cast(float)sv / 32768.0f) * scale;
    }
}

void runInvertedResidualBlock(
    MobileNetWorkspace* ws,
    const(float)* src,
    uint hIn,
    uint wIn,
    const(InvertedResidualConfig)* cfg,
    ulong seed,
    float* dst,
    uint* outH,
    uint* outW
) {
    uint cExp = cfg.cIn * cfg.expandRatio;
    uint hwIn = hIn * wIn;
    uint hMid = (hIn - 1) / cfg.stride + 1;
    uint wMid = (wIn - 1) / cfg.stride + 1;
    uint hwOut = hMid * wMid;

    // 1. 1x1 Expansion (when expandRatio > 1) + ReLU6
    const(float)* dwIn = src;
    if (cfg.expandRatio > 1) {
        fillWeights(ws.wExpand.ptr, cExp * cfg.cIn, seed + 1, 0.25f);
        fillWeights(ws.bExpand.ptr, cExp, seed + 2, 0.08f);
        pointwise1x1NhwcSimd(src, hwIn, cfg.cIn, cExp, ws.wExpand.ptr, ws.bExpand.ptr, true, ws.bufExp.ptr);
        dwIn = ws.bufExp.ptr;
    }

    // 2. 3x3 Depthwise + ReLU6
    fillWeights(ws.wDepthwise.ptr, 9 * cExp, seed + 3, 0.22f);
    fillWeights(ws.bDepthwise.ptr, cExp, seed + 4, 0.06f);
    depthwise3x3NhwcSimd(dwIn, hIn, wIn, cExp, cfg.stride, ws.wDepthwise.ptr, ws.bDepthwise.ptr, true, ws.bufDw.ptr);

    // 3. 1x1 Linear Bottleneck Projection (NO ReLU6!)
    fillWeights(ws.wProject.ptr, cfg.cOut * cExp, seed + 5, 0.18f);
    fillWeights(ws.bProject.ptr, cfg.cOut, seed + 6, 0.04f);
    pointwise1x1NhwcSimd(ws.bufDw.ptr, hwOut, cExp, cfg.cOut, ws.wProject.ptr, ws.bProject.ptr, false, dst);

    // 4. Residual skip connection when stride == 1 && cIn == cOut
    if (cfg.stride == 1 && cfg.cIn == cfg.cOut) {
        residualAddSimd(dst, src, hwOut * cfg.cOut);
    }

    *outH = hMid;
    *outW = wMid;
}

uint runMobileNetV2(MobileNetWorkspace* ws, ulong inputSeed) {
    // 1. Synthesize 32x32x3 NHWC input image
    fillWeights(ws.inputImg.ptr, IMG_H * IMG_W * IMG_C, inputSeed, 1.5f);

    // 2. Stem 3x3 conv (32x32x3 -> 16x16x16, stride=2, ReLU6)
    fillWeights(ws.wExpand.ptr, 16 * 9 * 3, 0x1001UL, 0.30f);
    fillWeights(ws.bExpand.ptr, 16, 0x1002UL, 0.10f);
    conv3x3StemNhwc(ws.inputImg.ptr, IMG_H, IMG_W, IMG_C, 16, 2, ws.wExpand.ptr, ws.bExpand.ptr, true, ws.bufA.ptr);

    static immutable InvertedResidualConfig[NUM_BLOCKS] kBlocks = [
        InvertedResidualConfig(1, 16, 16, 1), // 16x16x16 -> 16x16x16 (skip)
        InvertedResidualConfig(6, 16, 24, 2), // 16x16x16 -> 8x8x24
        InvertedResidualConfig(6, 24, 24, 1), // 8x8x24   -> 8x8x24 (skip)
        InvertedResidualConfig(6, 24, 32, 2), // 8x8x24   -> 4x4x32
        InvertedResidualConfig(6, 32, 32, 1), // 4x4x32   -> 4x4x32 (skip)
        InvertedResidualConfig(4, 32, 48, 1), // 4x4x32   -> 4x4x48
    ];

    uint curH = 16;
    uint curW = 16;
    float* src = ws.bufA.ptr;
    float* dst = ws.bufB.ptr;

    for (uint b = 0; b < NUM_BLOCKS; b++) {
        uint nextH = 0;
        uint nextW = 0;
        runInvertedResidualBlock(
            ws, src, curH, curW, &kBlocks[b],
            0x4D4E56320000UL + cast(ulong)b * 101UL,
            dst, &nextH, &nextW
        );
        curH = nextH;
        curW = nextW;
        float* tmp = src;
        src = dst;
        dst = tmp;
    }

    // 3. Head 1x1 conv (4x4x48 -> 4x4x64 + ReLU6)
    fillWeights(ws.wExpand.ptr, 64 * 48, 0x9001UL, 0.20f);
    fillWeights(ws.bExpand.ptr, 64, 0x9002UL, 0.05f);
    pointwise1x1NhwcSimd(src, curH * curW, 48, 64, ws.wExpand.ptr, ws.bExpand.ptr, true, dst);

    // 4. Global Average Pooling (4x4x64 -> 64) + Classifier FC (64 -> 16) + Softmax
    globalAvgPoolNhwcSimd(dst, curH, curW, 64, ws.pooled.ptr);
    fillWeights(ws.wProject.ptr, NUM_CLASSES * 64, 0xA001UL, 0.25f);
    fillWeights(ws.bProject.ptr, NUM_CLASSES, 0xA002UL, 0.05f);
    pointwise1x1NhwcSimd(ws.pooled.ptr, 1, 64, NUM_CLASSES, ws.wProject.ptr, ws.bProject.ptr, false, ws.logits.ptr);
    softmaxLogits(ws.logits.ptr, ws.probs.ptr, NUM_CLASSES);

    return curH * curW * 64;
}
