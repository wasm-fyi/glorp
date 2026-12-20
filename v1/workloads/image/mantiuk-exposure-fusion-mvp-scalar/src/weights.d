module weights;

import types;

nothrow @nogc:

// Computes Mertens quality weight maps (contrast, saturation, well-exposedness)
// for all NUM_EXP exposures and normalizes so sum_k W_k(x,y) == 1.
void computeNormalizedWeights(
    const(Float4)* exposures,
    ref const(FusionParams) params,
    float* weightsOut,
    float* lumaScratch
) {
    immutable float invTwoSig2 = 0.5f / (params.sigma * params.sigma);

    for (int k = 0; k < NUM_EXP; ++k) {
        const(Float4)* img = exposures + k * N_PIX;
        float* wPlane = weightsOut + k * N_PIX;

        // Pass 1: Compute Rec.709 grayscale luminance for Laplacian contrast
        for (int i = 0; i < N_PIX; ++i) {
            Float4 px = img[i];
            lumaScratch[i] = 0.2126f * px[0] + 0.7152f * px[1] + 0.0722f * px[2];
        }

        // Pass 2: Contrast * Saturation * Well-exposedness
        for (int y = 0; y < IMG_H; ++y) {
            int ym = y > 0 ? y - 1 : 0;
            int yp = y + 1 < IMG_H ? y + 1 : IMG_H - 1;
            for (int x = 0; x < IMG_W; ++x) {
                int xm = x > 0 ? x - 1 : 0;
                int xp = x + 1 < IMG_W ? x + 1 : IMG_W - 1;

                int idx = y * IMG_W + x;
                float c = 4.0f * lumaScratch[idx]
                        - lumaScratch[y * IMG_W + xm]
                        - lumaScratch[y * IMG_W + xp]
                        - lumaScratch[ym * IMG_W + x]
                        - lumaScratch[yp * IMG_W + x];
                float contrast = fabsF(c);

                Float4 px = img[idx];
                float r = px[0];
                float g = px[1];
                float b = px[2];
                float mu = (r + g + b) * 0.33333334f;
                float dr = r - mu;
                float dg = g - mu;
                float db = b - mu;
                float saturation = sqrtF((dr * dr + dg * dg + db * db) * 0.33333334f);

                float er = r - 0.5f;
                float eg = g - 0.5f;
                float eb = b - 0.5f;
                float exposed = expF(-(er * er + eg * eg + eb * eb) * invTwoSig2);

                float wc = (params.wc == 1.0f) ? (contrast + 1e-4f) : powF(contrast + 1e-4f, params.wc);
                float ws = (params.ws == 1.0f) ? (saturation + 1e-4f) : powF(saturation + 1e-4f, params.ws);
                float we = (params.we == 1.0f) ? (exposed + 1e-4f) : powF(exposed + 1e-4f, params.we);

                wPlane[idx] = wc * ws * we + 1.0e-7f;
            }
        }
    }

    // Normalize across exposures
    for (int i = 0; i < N_PIX; ++i) {
        float sumW = weightsOut[i] + weightsOut[N_PIX + i] + weightsOut[2 * N_PIX + i];
        float invSum = 1.0f / (sumW + 1.0e-12f);
        weightsOut[i] *= invSum;
        weightsOut[N_PIX + i] *= invSum;
        weightsOut[2 * N_PIX + i] *= invSum;
    }
}
