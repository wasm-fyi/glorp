module main;

import surface;
import filters;
import dag;

@nogc nothrow:

private __gshared FilterWorkspace g_ws;

private ulong fnv1a_u32(ulong h, uint v) {
    h ^= cast(ulong)(v & 0xFFu);
    h *= 1099511628211UL;
    h ^= cast(ulong)((v >> 8) & 0xFFu);
    h *= 1099511628211UL;
    h ^= cast(ulong)((v >> 16) & 0xFFu);
    h *= 1099511628211UL;
    h ^= cast(ulong)((v >> 24) & 0xFFu);
    h *= 1099511628211UL;
    return h;
}

private ulong hashSurfaceSrgb(ulong h, const Surface* s) {
    for (int i = 0; i < PIXELS; i++) {
        f32x4 p = s.data[i];
        float a = p[3];
        if (a < 0.0f) a = 0.0f;
        if (a > 1.0f) a = 1.0f;
        float invA = a > 1e-6f ? 1.0f / a : 0.0f;
        float lr = p[0] * invA;
        float lg = p[1] * invA;
        float lb = p[2] * invA;
        int r8 = cast(int)(linearToSrgb(lr) * 255.0f + 0.5f);
        int g8 = cast(int)(linearToSrgb(lg) * 255.0f + 0.5f);
        int b8 = cast(int)(linearToSrgb(lb) * 255.0f + 0.5f);
        int a8 = cast(int)(a * 255.0f + 0.5f);
        if (r8 < 0) r8 = 0; else if (r8 > 255) r8 = 255;
        if (g8 < 0) g8 = 0; else if (g8 > 255) g8 = 255;
        if (b8 < 0) b8 = 0; else if (b8 > 255) b8 = 255;
        if (a8 < 0) a8 = 0; else if (a8 > 255) a8 = 255;
        uint packed = (cast(uint)a8 << 24) | (cast(uint)b8 << 16) | (cast(uint)g8 << 8) | cast(uint)r8;
        h = fnv1a_u32(h, packed);
    }
    return h;
}

// DAG 1: Neon Glow + Drop Shadow + Hue-Rotated Bloom
private ulong runNeonBadgeDag(ulong h) {
    resetWorkspace(&g_ws);
    int src = addSourceGraphic(&g_ws);
    synthesizeSourceGraphic(&g_ws.slots[src], 0);

    int shadow = addDropShadow(&g_ws, src, 3.2f, 3.2f, 4, 5, srgbColorToLinearPremul(0.05f, 0.06f, 0.14f, 0.72f));
    int hue = addColorMatrix(&g_ws, src, makeHueRotateMatrix(42.0f));
    int bloom = addGaussianBlur(&g_ws, hue, 4.5f, 4.5f, EdgeMode.None);
    int satBloom = addColorMatrix(&g_ws, bloom, makeSaturateMatrix(1.6f));
    int screen = addBlend(&g_ws, satBloom, shadow, BlendMode.Screen);
    int[2] mergeList = [shadow, screen];
    int outNode = addMerge(&g_ws, mergeList);

    Surface* outSurf = evaluateNode(&g_ws, outNode);
    h = fnv1a_u32(h, cast(uint)g_ws.nodeCount);
    return hashSurfaceSrgb(h, outSurf);
}

// DAG 2: Frosted Glass Backdrop Blur + Saturate + Arithmetic Composite + Drop Shadow
private ulong runFrostedGlassDag(ulong h) {
    resetWorkspace(&g_ws);
    int src = addSourceGraphic(&g_ws);
    int bg = addBackgroundImage(&g_ws);
    synthesizeSourceGraphic(&g_ws.slots[src], 1);
    synthesizeBackground(&g_ws.slots[bg]);

    int bgBlur = addGaussianBlur(&g_ws, bg, 4.8f, 4.8f, EdgeMode.Duplicate);
    int bgVivid = addColorMatrix(&g_ws, bgBlur, makeSaturateMatrix(1.45f));
    int srcAlpha = addSourceAlpha(&g_ws, src);
    int maskedBg = addComposite(&g_ws, bgVivid, srcAlpha, CompositeOp.In);
    int glass = addComposite(&g_ws, src, maskedBg, CompositeOp.Arithmetic, 0.0f, 0.75f, 0.85f, 0.0f);
    int shadowed = addDropShadow(&g_ws, glass, 2.5f, 2.5f, 2, 4, srgbColorToLinearPremul(0.0f, 0.04f, 0.10f, 0.55f));
    int[2] layers = [bg, shadowed];
    int outNode = addMerge(&g_ws, layers);

    Surface* outSurf = evaluateNode(&g_ws, outNode);
    h = fnv1a_u32(h, cast(uint)g_ws.nodeCount);
    return hashSurfaceSrgb(h, outSurf);
}

// DAG 3: Embossed Sepia Specular Emblem
private ulong runEmbossedSepiaDag(ulong h) {
    resetWorkspace(&g_ws);
    int src = addSourceGraphic(&g_ws);
    synthesizeSourceGraphic(&g_ws.slots[src], 2);

    int alpha = addSourceAlpha(&g_ws, src);
    int blurred = addGaussianBlur(&g_ws, alpha, 2.2f, 2.2f, EdgeMode.None);
    int offLight = addOffset(&g_ws, blurred, -2, -2);
    int offDark = addOffset(&g_ws, blurred, 2, 2);
    int bevel = addComposite(&g_ws, offLight, offDark, CompositeOp.Out);
    int bevelClipped = addComposite(&g_ws, bevel, alpha, CompositeOp.In);
    int sepia = addColorMatrix(&g_ws, src, makeSepiaMatrix(0.80f));
    int emboss = addBlend(&g_ws, bevelClipped, sepia, BlendMode.Multiply);
    int[2] layers = [sepia, emboss];
    int outNode = addMerge(&g_ws, layers);

    Surface* outSurf = evaluateNode(&g_ws, outNode);
    h = fnv1a_u32(h, cast(uint)g_ws.nodeCount);
    return hashSurfaceSrgb(h, outSurf);
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;
    h = runNeonBadgeDag(h);
    h = runFrostedGlassDag(h);
    h = runEmbossedSepiaDag(h);
    return h;
}
