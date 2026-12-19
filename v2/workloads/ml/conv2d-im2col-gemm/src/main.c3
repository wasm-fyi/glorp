module main;
import im2col;
import sgemm;

const usz MAX_TENSOR = 64 * 32 * 32; // 65536 floats (256 KiB)
const usz MAX_WEIGHTS = 64 * 64 * 9; // 36864 floats
const usz MAX_COL = 64 * 9 * 32 * 32; // 589824 floats (~2.3 MiB)
const usz MAX_PACK = 64 * 64;

float[MAX_TENSOR] g_buf_a;
float[MAX_TENSOR] g_buf_b;
float[MAX_TENSOR] g_ref;
float[MAX_WEIGHTS] g_weights;
float[128] g_bias;
float[MAX_COL] g_col;
float[MAX_PACK] g_pack_a;
float[MAX_PACK] g_pack_b;

fn ulong splitmix64(ulong* state)
{
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    for (uint s = 0; s < 64; s += 8)
    {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn float fabs_f(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn void fill_deterministic(float* dst, usz count, ulong seed, float scale)
{
    ulong rng = seed;
    for (usz i = 0; i < count; i++)
    {
        ulong z = splitmix64(&rng);
        short sv = (short)((z >> 48) & 0xFFFF);
        dst[i] = ((float)sv / 32768.0f) * scale;
    }
}

fn ulong verify_kat()
{
    im2col::Conv2DParams[4] tests = {
        { 12, 16, 12, 12, 3, 3, 1, 1, 1, 1, 1, 1, 1, true },  // standard 3x3
        { 12, 16, 13, 13, 3, 3, 2, 2, 1, 1, 1, 1, 1, false }, // strided 3x3 s=2
        { 8, 12, 14, 14, 3, 3, 1, 1, 2, 2, 2, 2, 1, true },   // dilated 3x3 d=2
        { 16, 24, 10, 10, 3, 3, 1, 1, 1, 1, 1, 1, 4, true },  // grouped 3x3 g=4
    };

    for (usz t = 0; t < 4; t++)
    {
        im2col::Conv2DParams p = tests[t];
        usz in_sz = (usz)p.c_in * p.h_in * p.w_in;
        uint c_in_g = p.c_in / p.groups;
        usz w_sz = (usz)p.c_out * c_in_g * p.kh * p.kw;
        uint h_out = im2col::calc_out_h(&p);
        uint w_out = im2col::calc_out_w(&p);
        usz out_sz = (usz)p.c_out * h_out * w_out;

        fill_deterministic(&g_buf_a[0], in_sz, 0xA000 + (ulong)t, 1.0f);
        fill_deterministic(&g_weights[0], w_sz, 0xB000 + (ulong)t, 0.35f);
        fill_deterministic(&g_bias[0], p.c_out, 0xC000 + (ulong)t, 0.15f);

        sgemm::conv2d_im2col_sgemm(&g_buf_a[0], &g_weights[0], &g_bias[0], &p, &g_buf_b[0], &g_col[0], &g_pack_a[0], &g_pack_b[0]);
        im2col::direct_conv2d_ref(&g_buf_a[0], &g_weights[0], &g_bias[0], &p, &g_ref[0]);

        for (usz i = 0; i < out_sz; i++)
        {
            if (fabs_f(g_buf_b[i] - g_ref[i]) > 1e-4f)
            {
                return 0xDEAD0001 + (ulong)t;
            }
        }
    }
    return 0;
}

fn ulong benchmark() @export("benchmark")
{
    ulong err = verify_kat();
    if (err != 0) return err;

    // 5-layer multi-type Conv2D pipeline: 3x32x32 -> 24x32x32 -> 32x16x16 -> 32x16x16 (dil=2) -> 48x16x16 (g=4) -> 64x16x16 (1x1)
    im2col::Conv2DParams[5] layers = {
        { 3,  24, 32, 32, 3, 3, 1, 1, 1, 1, 1, 1, 1, true },
        { 24, 32, 32, 32, 3, 3, 2, 2, 1, 1, 1, 1, 1, true },
        { 32, 32, 16, 16, 3, 3, 1, 1, 2, 2, 2, 2, 1, true },
        { 32, 48, 16, 16, 3, 3, 1, 1, 1, 1, 1, 1, 4, true },
        { 48, 64, 16, 16, 1, 1, 1, 1, 0, 0, 1, 1, 1, false },
    };

    ulong h = 14695981039346656037;

    for (uint sample = 0; sample < 2; sample++)
    {
        fill_deterministic(&g_buf_a[0], 3 * 32 * 32, 0x1234567800 + (ulong)sample, 1.2f);
        float* src = &g_buf_a[0];
        float* dst = &g_buf_b[0];

        for (usz l = 0; l < 5; l++)
        {
            im2col::Conv2DParams p = layers[l];
            uint c_in_g = p.c_in / p.groups;
            usz w_sz = (usz)p.c_out * c_in_g * p.kh * p.kw;
            fill_deterministic(&g_weights[0], w_sz, 0x9E3779B900 + (ulong)l * 17, 0.22f);
            fill_deterministic(&g_bias[0], p.c_out, 0xBF58476D00 + (ulong)l * 31, 0.05f);

            sgemm::conv2d_im2col_sgemm(src, &g_weights[0], &g_bias[0], &p, dst, &g_col[0], &g_pack_a[0], &g_pack_b[0]);

            float* tmp = src;
            src = dst;
            dst = tmp;
        }

        // Final output is in `src` (after 5 swaps: g_buf_b), shape 64 x 16 x 16 = 16384 floats
        usz final_len = 64 * 16 * 16;
        for (usz i = 0; i + 3 < final_len; i += 4)
        {
            ulong packed = 0;
            for (usz lane = 0; lane < 4; lane++)
            {
                float v = src[i + lane] * 4096.0f;
                int q = (int)(v >= 0.0f ? v + 0.5f : v - 0.5f);
                if (q > 32767) q = 32767;
                if (q < -32767) q = -32767;
                packed |= ((ulong)(ushort)(short)q) << (lane * 16);
            }
            h = fnv1a_u64(h, packed);
        }
    }

    return h;
}
