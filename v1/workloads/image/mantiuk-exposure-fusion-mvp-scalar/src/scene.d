module scene;

import types;

nothrow @nogc:

// Synthesizes a high-dynamic-range radiance field (with 1000:1 dynamic range)
// and captures NUM_EXP=3 bracketed LDR exposures (underexposed, mid, overexposed).
void synthesizeExposureBracket(int sceneId, Float4* exposures) {
    immutable float[NUM_EXP] evStops = [-2.2f, 0.0f, 2.2f];
    float[NUM_EXP] gains;
    foreach (k; 0 .. NUM_EXP) {
        gains[k] = expF(evStops[k] * 0.69314718f);
    }

    for (int y = 0; y < IMG_H; ++y) {
        float fy = (cast(float)y + 0.5f) / cast(float)IMG_H;
        for (int x = 0; x < IMG_W; ++x) {
            float fx = (cast(float)x + 0.5f) / cast(float)IMG_W;

            float radR, radG, radB;

            if (sceneId == 0) {
                // Indoor architectural window scene: bright sky/sun through window + dim interior checker
                bool inWindow = (fx > 0.24f && fx < 0.76f && fy > 0.14f && fy < 0.62f);
                bool mullion = ((fabsF(fx - 0.50f) < 0.018f) || (fabsF(fy - 0.38f) < 0.018f)) && inWindow;

                if (inWindow && !mullion) {
                    float dx = fx - 0.56f;
                    float dy = fy - 0.28f;
                    float r2 = dx * dx + dy * dy;
                    float sun = 18.0f * expF(-r2 * 110.0f);
                    float sky = 3.2f + 2.5f * (1.0f - fy);
                    radR = sky * 0.85f + sun * 1.15f;
                    radG = sky * 0.96f + sun * 1.00f;
                    radB = sky * 1.25f + sun * 0.75f;
                } else {
                    float wall = 0.045f + 0.085f * (1.0f - fy) + 0.04f * fx;
                    int cx = (x >> 3) & 1;
                    int cy = (y >> 3) & 1;
                    float tile = (cx ^ cy) != 0 ? 1.45f : 0.72f;
                    float lampDx = fx - 0.14f;
                    float lampDy = fy - 0.78f;
                    float lamp = 0.55f * expF(-(lampDx * lampDx + lampDy * lampDy) * 38.0f);
                    radR = wall * tile * 1.15f + lamp * 1.3f;
                    radG = wall * tile * 0.95f + lamp * 0.95f;
                    radB = wall * tile * 0.78f + lamp * 0.45f;
                    if (mullion) {
                        radR *= 0.25f;
                        radG *= 0.25f;
                        radB *= 0.25f;
                    }
                }
            } else {
                // Night cityscape with neon signs, glowing rings, and shadowed foreground
                float bg = 0.025f + 0.04f * (1.0f - fy);
                float dx1 = fx - 0.30f;
                float dy1 = fy - 0.35f;
                float d1 = sqrtF(dx1 * dx1 + dy1 * dy1);
                float ring1 = 10.0f * expF(-fabsF(d1 - 0.15f) * 60.0f);

                float dx2 = fx - 0.70f;
                float dy2 = fy - 0.46f;
                float d2 = sqrtF(dx2 * dx2 + dy2 * dy2);
                float ring2 = 8.5f * expF(-fabsF(d2 - 0.13f) * 55.0f);

                float stripe = ((x + y) % 12 < 6) ? 1.35f : 0.65f;
                float street = (fy > 0.72f) ? (0.08f * stripe) : 0.0f;

                radR = bg * 0.7f + ring1 * 1.25f + ring2 * 0.25f + street * 1.1f;
                radG = bg * 0.8f + ring1 * 0.20f + ring2 * 1.15f + street * 0.95f;
                radB = bg * 1.3f + ring1 * 0.85f + ring2 * 1.30f + street * 1.05f;
            }

            // Add fine deterministic micro-detail texture
            uint h = cast(uint)(x * 73856093 ^ y * 19349663 ^ sceneId * 83492791);
            h = (h ^ (h >> 13)) * 1274126177u;
            float micro = 0.94f + 0.12f * (cast(float)(h & 0xFFu) / 255.0f);
            radR *= micro;
            radG *= micro;
            radB *= micro;

            int pidx = y * IMG_W + x;
            foreach (k; 0 .. NUM_EXP) {
                float g = gains[k];
                // Camera response curve: soft shoulder + sRGB-like gamma
                float cr = (radR * g) / (1.0f + radR * g * 0.22f);
                float cg = (radG * g) / (1.0f + radG * g * 0.22f);
                float cb = (radB * g) / (1.0f + radB * g * 0.22f);
                cr = powF(clampF(cr, 0.0f, 1.0f), 0.454545f);
                cg = powF(clampF(cg, 0.0f, 1.0f), 0.454545f);
                cb = powF(clampF(cb, 0.0f, 1.0f), 0.454545f);

                Float4 px = makeFloat4(cr, cg, cb, 1.0f);
                exposures[k * N_PIX + pidx] = px;
            }
        }
    }
}
