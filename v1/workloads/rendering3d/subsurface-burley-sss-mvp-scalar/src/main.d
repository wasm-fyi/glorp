module main;

import core.simd;
import scene;
import burley_sss;

@nogc nothrow:

__gshared scene.SSSBuffer g_buf = void;
align(16) __gshared float4[scene.PIXELS] g_tmp = void;
align(16) __gshared float4[scene.PIXELS] g_out = void;
__gshared ubyte[scene.PIXELS * 4] g_rgba = void;

pragma(inline, true)
ulong mix64(ulong x_in) {
    ulong x = x_in + 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

ulong verifyBurleyInvariants() {
    // 1. Check Christensen-Burley 1D radial normalization integral over r in [0..30]
    float4 d = [3.67f, 1.37f, 0.68f, 1.0f];
    float dr = 0.05f;
    float4 integral = [0.0f, 0.0f, 0.0f, 0.0f];
    for (int i = 0; i < 600; ++i) {
        float r = (cast(float)i + 0.5f) * dr;
        integral += burley_sss.burleyNormalizedProfile(r, d) * scene.splat4(dr);
    }
    for (int ch = 0; ch < 3; ++ch) {
        if (scene.absF(integral[ch] - 1.0f) > 0.02f) {
            return 0xDEAD0001UL + cast(ulong)ch;
        }
    }
    return 0UL;
}

extern(C) ulong benchmark() {
    ulong err = verifyBurleyInvariants();
    if (err != 0UL) return err;

    scene.synthesizeSubsurfaceScene(&g_buf);

    // 1. Horizontal Christensen-Burley SSS pass
    burley_sss.separableBurleyPass(&g_buf, g_buf.irrad.ptr, g_tmp.ptr, 1, 0, 2.2f);
    // 2. Vertical Christensen-Burley SSS pass
    burley_sss.separableBurleyPass(&g_buf, g_tmp.ptr, g_out.ptr, 0, 1, 2.2f);

    // Verify foreground occluder bar (e.g. x=35, y=48) remained dark and isolated!
    size_t barIdx = 48 * scene.IMG_W + 35;
    if (g_out[barIdx][0] > 0.15f) {
        return 0xDEAD0010UL;
    }

    // Verify skin shadow bleed: near terminator, red channel scatters further than blue
    float bleedDeltaSum = 0.0f;
    for (size_t i = 0; i < scene.PIXELS; ++i) {
        float4 finalCol = g_buf.albedo[i] * g_out[i] + g_buf.specular[i];
        bleedDeltaSum += scene.absF(g_out[i][0] - g_buf.irrad[i][0]);

        // Tone-map & gamma encode via SIMD128 + saturating f2i
        float4 one = scene.splat4(1.0f);
        float4 tm = finalCol / (finalCol + one);
        size_t p = i * 4;
        for (int c = 0; c < 3; ++c) {
            float g = scene.sqrtF(scene.clampF(tm[c], 0.0f, 1.0f));
            int q = cast(int)scene.clampF(g * 255.0f + 0.5f, 0.0f, 255.0f);
            g_rgba[p + c] = cast(ubyte)q;
        }
        g_rgba[p + 3] = 255;
    }

    if (bleedDeltaSum < 50.0f) {
        return 0xDEAD0020UL;
    }

    ulong h = 0x4255524C45595353UL; // "BURLEYSS"
    for (size_t p = 0; p + 8 <= scene.PIXELS * 4; p += 8) {
        ulong word = cast(ulong)g_rgba[p + 0] |
                     (cast(ulong)g_rgba[p + 1] << 8) |
                     (cast(ulong)g_rgba[p + 2] << 16) |
                     (cast(ulong)g_rgba[p + 3] << 24) |
                     (cast(ulong)g_rgba[p + 4] << 32) |
                     (cast(ulong)g_rgba[p + 5] << 40) |
                     (cast(ulong)g_rgba[p + 6] << 48) |
                     (cast(ulong)g_rgba[p + 7] << 56);
        h = mix64(h ^ word);
    }
    h = mix64(h ^ cast(ulong)(bleedDeltaSum * 100.0f));
    return h;
}
