module scene;

import types;

extern (C) @nogc nothrow:

// Deterministic xorshift64* PRNG
private struct Rng {
    ulong state;

    ulong nextU64() @nogc nothrow {
        ulong x = state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        state = x;
        return x * 0x2545F4914F6CDD1DUL;
    }

    // Uniform in [0.0f, 1.0f)
    float nextUniform() @nogc nothrow {
        uint u = cast(uint)(nextU64() >> 40); // 24-bit mantissa precision
        return cast(float)u * (1.0f / 16777216.0f);
    }

    // Standard normal N(0, 1) via Irwin-Hall (sum of 12 uniforms - 6.0)
    // Pure arithmetic, zero transcendental calls, exact cross-engine determinism
    float nextGaussian() @nogc nothrow {
        float s = 0.0f;
        for (int i = 0; i < 12; i++) {
            s += nextUniform();
        }
        return s - 6.0f;
    }
}

// Fast polynomial cosine approximation for procedural zone-plate textures
private float fastCos(float x) @nogc nothrow {
    enum float TWO_PI = 6.2831853071795864769f;
    enum float INV_TWO_PI = 0.15915494309189533577f;
    float k = cast(float)cast(int)(x * INV_TWO_PI + (x >= 0.0f ? 0.5f : -0.5f));
    float t = x - k * TWO_PI;
    // t in [-pi, pi], fold to [-pi/2, pi/2]
    float sign = 1.0f;
    enum float PI = 3.1415926535897932385f;
    enum float HALF_PI = 1.5707963267948966192f;
    if (t > HALF_PI) {
        t = PI - t;
        sign = -1.0f;
    } else if (t < -HALF_PI) {
        t = -PI - t;
        sign = -1.0f;
    }
    float t2 = t * t;
    // 6th-order minimax-like Taylor polynomial
    float c = 1.0f + t2 * (-0.5f + t2 * (0.041666667f - t2 * 0.001388889f));
    return sign * c;
}

// Synthesizes a 3-frame video sequence with rich repetitive structure (ideal for BM3D):
// - Smooth sky gradient + repeating architectural stripes
// - Diagonal textured bars that translate cleanly by (+2, +1) px/frame
// - Concentric circular target moving across frames
// - Fine checkerboard patch region
// Adds deterministic AWGN with standard deviation NOISE_SIGMA.
void generateTestSequence(VideoWorkspace* ws) @nogc nothrow {
    Rng rng;
    rng.state = 0x9E3779B97F4A7C15UL ^ 0xB33D0001CAFEBABEUL;

    for (size_t f = 0; f < NUM_FRAMES; f++) {
        const float dx = cast(float)(f * 2);
        const float dy = cast(float)(f);

        for (size_t y = 0; y < HEIGHT; y++) {
            const float fy = cast(float)y;
            for (size_t x = 0; x < WIDTH; x++) {
                const float fx = cast(float)x;

                // 1. Base smooth luma gradient
                float val = 44.0f + 1.15f * fx + 0.95f * fy;

                // 2. Repeating diagonal bars in upper-left quadrant
                if (x < 36 && y < 34) {
                    float diag = (fx - dx) + 0.5f * (fy - dy);
                    int band = (cast(int)(diag + 128.0f) >> 2) & 1;
                    val = band ? 196.0f : 58.0f;
                    val += 0.35f * fx;
                }

                // 3. Textured checkerboard / architectural windows in bottom-left
                if (x >= 4 && x < 30 && y >= 38 && y < 60) {
                    int gx = (cast(int)x - cast(int)f) & 7;
                    int gy = (cast(int)y) & 7;
                    bool win = (gx >= 1 && gx <= 5 && gy >= 1 && gy <= 5);
                    val = win ? 210.0f : 72.0f;
                }

                // 4. Moving circular disc with concentric rings in right half
                const float cx = 44.0f + dx;
                const float cy = 30.0f + dy;
                const float rx = fx - cx;
                const float ry = fy - cy;
                const float r2 = rx * rx + ry * ry;
                if (r2 < 256.0f) { // radius 16
                    float r = glorp_sqrtf(r2);
                    val = 132.0f + 78.0f * fastCos(r * 0.78f);
                }

                // 5. Sharp bright moving rectangle (hard edge benchmark)
                const float bx0 = 34.0f - dx;
                const float by0 = 46.0f - dy;
                if (fx >= bx0 && fx < bx0 + 18.0f && fy >= by0 && fy < by0 + 12.0f) {
                    val = 228.0f - 1.5f * (fy - by0);
                }

                const float cleanVal = clampPixel(val);
                const float noise = rng.nextGaussian() * NOISE_SIGMA;
                const float noisyVal = clampPixel(cleanVal + noise);

                const size_t idx = pixelIndex(f, y, x);
                ws.clean[idx] = cleanVal;
                ws.noisy[idx] = noisyVal;
                ws.basic[idx] = 0.0f;
                ws.finalImg[idx] = 0.0f;
            }
        }
    }
}
