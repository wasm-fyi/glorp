module db4_qmf;

import core.simd;
import ldc.simd;

@nogc nothrow:

/// Daubechies-4 (4-tap orthonormal QMF) scaling filter coefficients:
///   h0 = (1 + sqrt(3)) / (4 * sqrt(2))
///   h1 = (3 + sqrt(3)) / (4 * sqrt(2))
///   h2 = (3 - sqrt(3)) / (4 * sqrt(2))
///   h3 = (1 - sqrt(3)) / (4 * sqrt(2))
enum float H0 =  0.48296291314453414f;
enum float H1 =  0.8365163037378079f;
enum float H2 =  0.22414386804201339f;
enum float H3 = -0.12940952255126037f;

/// Orthonormal quadrature mirror wavelet (high-pass) coefficients: g_k = (-1)^k * h_{3-k}
enum float G0 = -0.12940952255126037f; // +h3
enum float G1 = -0.22414386804201339f; // -h2
enum float G2 =  0.8365163037378079f;  // +h1
enum float G3 = -0.48296291314453414f; // -h0

enum size_t FRAME_LEN = 2048;
enum size_t MAX_LEVELS = 6;

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 abs4(float4 v) {
    uint4 bits = cast(uint4) v;
    uint4 mask = [0x7FFFFFFFu, 0x7FFFFFFFu, 0x7FFFFFFFu, 0x7FFFFFFFu];
    return cast(float4)(bits & mask);
}

/// Forward 1-level 4-channel SIMD128 Daubechies-4 QMF analysis on `len` samples
/// (len must be even and >= 4). Writes low-pass approximation to `dst[0 .. half]`
/// and high-pass detail to `dst[half .. len]`.
void dwtStep4(const(float4)* src, float4* dst, size_t len) {
    const size_t half = len >> 1;
    const size_t mask = len - 1;
    const float4 vh0 = splat4(H0);
    const float4 vh1 = splat4(H1);
    const float4 vh2 = splat4(H2);
    const float4 vh3 = splat4(H3);
    const float4 vg0 = splat4(G0);
    const float4 vg1 = splat4(G1);
    const float4 vg2 = splat4(G2);
    const float4 vg3 = splat4(G3);

    for (size_t i = 0; i < half; ++i) {
        size_t k = i << 1;
        float4 x0 = src[k & mask];
        float4 x1 = src[(k + 1) & mask];
        float4 x2 = src[(k + 2) & mask];
        float4 x3 = src[(k + 3) & mask];

        dst[i]        = vh0 * x0 + vh1 * x1 + vh2 * x2 + vh3 * x3;
        dst[half + i] = vg0 * x0 + vg1 * x1 + vg2 * x2 + vg3 * x3;
    }
}

/// Inverse 1-level 4-channel SIMD128 Daubechies-4 QMF synthesis.
/// Reads approximation `src[0 .. half]` and detail `src[half .. len]` and reconstructs `dst[0 .. len]`.
void idwtStep4(const(float4)* src, float4* dst, size_t len) {
    const size_t half = len >> 1;
    const size_t hmask = half - 1;
    const float4 vh0 = splat4(H0);
    const float4 vh1 = splat4(H1);
    const float4 vh2 = splat4(H2);
    const float4 vh3 = splat4(H3);
    const float4 vg0 = splat4(G0);
    const float4 vg1 = splat4(G1);
    const float4 vg2 = splat4(G2);
    const float4 vg3 = splat4(G3);

    for (size_t i = 0; i < half; ++i) {
        size_t prev = (i + half - 1) & hmask;
        float4 a_prev = src[prev];
        float4 d_prev = src[half + prev];
        float4 a_cur  = src[i];
        float4 d_cur  = src[half + i];

        // Even output sample: H2*a_prev + G2*d_prev + H0*a_cur + G0*d_cur
        dst[i << 1] = vh2 * a_prev + vg2 * d_prev + vh0 * a_cur + vg0 * d_cur;
        // Odd output sample:  H3*a_prev + G3*d_prev + H1*a_cur + G1*d_cur
        dst[(i << 1) + 1] = vh3 * a_prev + vg3 * d_prev + vh1 * a_cur + vg1 * d_cur;
    }
}

/// Multi-resolution 6-level DWT forward pass in-place using scratch buffer.
void dwtForwardTree(float4* buf, float4* scratch, size_t len, size_t levels) {
    size_t cur_len = len;
    for (size_t lvl = 0; lvl < levels; ++lvl) {
        dwtStep4(buf, scratch, cur_len);
        for (size_t i = 0; i < cur_len; ++i) {
            buf[i] = scratch[i];
        }
        cur_len >>= 1;
    }
}

/// Multi-resolution 6-level IDWT reconstruction pass in-place using scratch buffer.
void dwtInverseTree(float4* buf, float4* scratch, size_t len, size_t levels) {
    size_t cur_len = len >> (levels - 1);
    for (size_t lvl = 0; lvl < levels; ++lvl) {
        idwtStep4(buf, scratch, cur_len);
        for (size_t i = 0; i < cur_len; ++i) {
            buf[i] = scratch[i];
        }
        cur_len <<= 1;
    }
}

/// Transient-aware soft-threshold denoising on wavelet detail subbands.
/// Computes per-subband energy & performs soft-shrinkage while preserving transients.
float4 denoiseSubbands(float4* coeffs, size_t len, size_t levels, float base_thresh) {
    float4 total_energy = splat4(0.0f);
    size_t cur_len = len;
    for (size_t lvl = 0; lvl < levels; ++lvl) {
        size_t half = cur_len >> 1;
        // Finer levels get slightly stronger denoising; coarser levels preserve low-freq body
        float lvl_scale = 1.0f / (1.0f + 0.35f * cast(float) lvl);
        float4 thresh = splat4(base_thresh * lvl_scale);
        float4 zero = splat4(0.0f);

        for (size_t i = half; i < cur_len; ++i) {
            float4 c = coeffs[i];
            total_energy += c * c;

            float4 mag = abs4(c);
            // Soft shrinkage: sign(c) * max(0, |c| - thresh)
            float4 shrunk_mag = mag - thresh;
            // Clamp negative to 0 via bitmask on sign bit
            int4 neg_mask = cast(int4) shrunk_mag;
            // If shrunk_mag > 0, keep shrunk_mag with original sign, else 0
            float4 pos_mag = zero;
            foreach (lane; 0 .. 4) {
                if (shrunk_mag[lane] > 0.0f) {
                    pos_mag[lane] = (c[lane] >= 0.0f) ? shrunk_mag[lane] : -shrunk_mag[lane];
                }
            }
            coeffs[i] = pos_mag;
            cast(void) neg_mask;
        }
        cur_len = half;
    }
    return total_energy;
}
