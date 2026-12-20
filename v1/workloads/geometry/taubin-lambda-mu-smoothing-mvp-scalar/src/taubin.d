module taubin;

import core.simd;

@nogc nothrow:

enum uint TORUS_U = 48;
enum uint TORUS_V = 32;
enum size_t NUM_VERTS = TORUS_U * TORUS_V;        // 1,536 vertices
enum size_t NUM_TRIS = TORUS_U * TORUS_V * 2;     // 3,072 triangles

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

/// Fast deterministic sin/cos in pure D (-betterC, no libm dependency).
float fastSin(float x) {
    enum float TWO_PI = 6.28318530718f;
    enum float PI = 3.14159265359f;
    // Range reduce to [-PI, PI]
    int k = cast(int)(x / TWO_PI + (x >= 0.0f ? 0.5f : -0.5f));
    x -= cast(float)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return x * (1.0f - x2 * (0.16666667f - x2 * (0.0083333338f - x2 * 0.00019841270f)));
}

float fastCos(float x) {
    return fastSin(x + 1.57079632679f);
}

/// Generates a closed genus-1 torus mesh with deterministic high-frequency displacement noise.
void generateNoisyTorus(float4* pos, uint* tris) {
    enum float MAJOR_R = 2.4f;
    enum float MINOR_R = 0.85f;
    enum float TWO_PI = 6.28318530718f;

    ulong rng = 0x7A0B_1E99_1234_5678UL;

    for (uint iu = 0; iu < TORUS_U; ++iu) {
        float u = (cast(float)iu / cast(float)TORUS_U) * TWO_PI;
        float cu = fastCos(u);
        float su = fastSin(u);

        for (uint iv = 0; iv < TORUS_V; ++iv) {
            float v = (cast(float)iv / cast(float)TORUS_V) * TWO_PI;
            float cv = fastCos(v);
            float sv = fastSin(v);

            // High-frequency radial jitter + checkerboard ripple
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = rng;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z = z ^ (z >> 31);
            float jitter = (cast(float)(cast(uint)(z >> 40)) / 16777216.0f) * 2.0f - 1.0f;
            float ripple = ((iu ^ iv) & 1) ? 0.045f : -0.045f;
            float disp = ripple + 0.032f * jitter;

            float rad = MINOR_R + disp;
            float ring = MAJOR_R + rad * cv;
            float x = ring * cu;
            float y = ring * su;
            float zc = rad * sv;

            size_t idx = cast(size_t)iu * TORUS_V + iv;
            float4 vpos = splat4(0.0f);
            vpos[0] = x;
            vpos[1] = y;
            vpos[2] = zc;
            pos[idx] = vpos;
        }
    }

    size_t t = 0;
    for (uint iu = 0; iu < TORUS_U; ++iu) {
        uint nu = (iu + 1) % TORUS_U;
        for (uint iv = 0; iv < TORUS_V; ++iv) {
            uint nv = (iv + 1) % TORUS_V;

            uint v00 = iu * TORUS_V + iv;
            uint v10 = nu * TORUS_V + iv;
            uint v11 = nu * TORUS_V + nv;
            uint v01 = iu * TORUS_V + nv;

            tris[t * 3 + 0] = v00;
            tris[t * 3 + 1] = v10;
            tris[t * 3 + 2] = v11;
            ++t;

            tris[t * 3 + 0] = v00;
            tris[t * 3 + 1] = v11;
            tris[t * 3 + 2] = v01;
            ++t;
        }
    }
}

/// Computes inverse valence weights (1.0 / directed_half_edge_count) per vertex.
void computeValenceWeights(const(uint)* tris, size_t num_tris, float* inv_val, size_t num_verts) {
    uint[NUM_VERTS] counts;
    for (size_t i = 0; i < num_verts; ++i) counts[i] = 0;

    for (size_t t = 0; t < num_tris; ++t) {
        uint a = tris[t * 3 + 0];
        uint b = tris[t * 3 + 1];
        uint c = tris[t * 3 + 2];
        counts[a] += 2;
        counts[b] += 2;
        counts[c] += 2;
    }

    for (size_t i = 0; i < num_verts; ++i) {
        inv_val[i] = counts[i] > 0 ? (1.0f / cast(float)counts[i]) : 0.0f;
    }
}

/// Accumulates valence-weighted umbrella Laplacian deltas across all triangle half-edges
/// and applies one Taubin step: p_i <- p_i + weight * L(p_i).
void taubinSubstep(
    float4* pos,
    float4* delta,
    const(float)* inv_val,
    const(uint)* tris,
    size_t num_verts,
    size_t num_tris,
    float step_weight
) {
    float4 zero4 = splat4(0.0f);
    for (size_t i = 0; i < num_verts; ++i) {
        delta[i] = zero4;
    }

    for (size_t t = 0; t < num_tris; ++t) {
        uint ia = tris[t * 3 + 0];
        uint ib = tris[t * 3 + 1];
        uint ic = tris[t * 3 + 2];

        float4 pa = pos[ia];
        float4 pb = pos[ib];
        float4 pc = pos[ic];

        float4 dab = pb - pa;
        float4 dbc = pc - pb;
        float4 dca = pa - pc;

        delta[ia] += dab - dca; // (pb - pa) + (pc - pa)
        delta[ib] += dbc - dab; // (pc - pb) + (pa - pb)
        delta[ic] += dca - dbc; // (pa - pc) + (pb - pc)
    }

    float4 sw = splat4(step_weight);
    for (size_t i = 0; i < num_verts; ++i) {
        float4 scale = sw * splat4(inv_val[i]);
        pos[i] += delta[i] * scale;
    }
}

/// Computes signed closed mesh volume = (1/6) * sum p0 . (p1 x p2).
float computeSignedVolume(const(float4)* pos, const(uint)* tris, size_t num_tris) {
    float vol6 = 0.0f;
    for (size_t t = 0; t < num_tris; ++t) {
        float4 a = pos[tris[t * 3 + 0]];
        float4 b = pos[tris[t * 3 + 1]];
        float4 c = pos[tris[t * 3 + 2]];
        float cx = b[1] * c[2] - b[2] * c[1];
        float cy = b[2] * c[0] - b[0] * c[2];
        float cz = b[0] * c[1] - b[1] * c[0];
        vol6 += a[0] * cx + a[1] * cy + a[2] * cz;
    }
    return vol6 / 6.0f;
}

/// Computes total squared Laplacian roughness energy across all vertices.
float computeLaplacianEnergy(
    const(float4)* pos,
    float4* delta,
    const(float)* inv_val,
    const(uint)* tris,
    size_t num_verts,
    size_t num_tris
) {
    float4 zero4 = splat4(0.0f);
    for (size_t i = 0; i < num_verts; ++i) delta[i] = zero4;

    for (size_t t = 0; t < num_tris; ++t) {
        uint ia = tris[t * 3 + 0];
        uint ib = tris[t * 3 + 1];
        uint ic = tris[t * 3 + 2];
        float4 pa = pos[ia];
        float4 pb = pos[ib];
        float4 pc = pos[ic];
        float4 dab = pb - pa;
        float4 dbc = pc - pb;
        float4 dca = pa - pc;
        delta[ia] += dab - dca;
        delta[ib] += dbc - dab;
        delta[ic] += dca - dbc;
    }

    float energy = 0.0f;
    for (size_t i = 0; i < num_verts; ++i) {
        float4 l = delta[i] * splat4(inv_val[i]);
        float4 l2 = l * l;
        energy += l2[0] + l2[1] + l2[2];
    }
    return energy;
}
