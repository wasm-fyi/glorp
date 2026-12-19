module main;

import types;
import scene;
import weights;
import pyramid;

nothrow @nogc:

private __gshared Float4[NUM_EXP * N_PIX] g_exposures = 0.0f;
private __gshared float[NUM_EXP * N_PIX] g_weights = 0.0f;
private __gshared float[N_PIX] g_lumaScratch = 0.0f;
private __gshared Float4[PYR_TOTAL] g_fusedPyr = 0.0f;
private __gshared Float4[PYR_TOTAL] g_imgPyr = 0.0f;
private __gshared float[PYR_TOTAL] g_wPyr = 0.0f;
private __gshared Float4[N_PIX] g_tmpRGBA = 0.0f;
private __gshared Float4[N_PIX] g_expRGBA = 0.0f;
private __gshared float[N_PIX] g_tmpScalar = 0.0f;
private __gshared ubyte[N_PIX * 4] g_outRGBA8 = 0;

extern(C) ulong benchmark() {
    ulong h = fnv1a64Init();

    immutable FusionParams[2] configs = [
        FusionParams(1.0f, 1.0f, 1.0f, 0.20f),
        FusionParams(1.2f, 0.8f, 1.0f, 0.22f),
    ];

    for (int sceneId = 0; sceneId < 2; ++sceneId) {
        synthesizeExposureBracket(sceneId, g_exposures.ptr);
        computeNormalizedWeights(g_exposures.ptr, configs[sceneId], g_weights.ptr, g_lumaScratch.ptr);

        // Sanity invariant: normalized weights sum to ~1.0 at sampled pixels
        for (int s = 0; s < N_PIX; s += 257) {
            float ws = g_weights[s] + g_weights[N_PIX + s] + g_weights[2 * N_PIX + s];
            if (fabsF(ws - 1.0f) > 1.0e-4f) {
                return 0xDEAD0001UL;
            }
        }

        ulong energyQ16 = 0;
        runMertensFusion(
            g_exposures.ptr,
            g_weights.ptr,
            g_fusedPyr.ptr,
            g_imgPyr.ptr,
            g_wPyr.ptr,
            g_tmpRGBA.ptr,
            g_expRGBA.ptr,
            g_tmpScalar.ptr,
            g_outRGBA8.ptr,
            energyQ16
        );

        h = fnv1a64Bytes(h, g_outRGBA8.ptr, N_PIX * 4);
        h = fnv1a64U64(h, energyQ16);
    }

    return h;
}
