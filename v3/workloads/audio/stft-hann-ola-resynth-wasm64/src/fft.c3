module fft;
import math_det;

const usz FFT_N = 512;
const usz FFT_LOG2 = 9;

struct FftTables
{
    float[FFT_N / 2] cos_tbl;
    float[FFT_N / 2] sin_tbl;
    ushort[FFT_N] bitrev;
}

fn void init_tables(FftTables* tbl)
{
    for (usz i = 0; i < FFT_N / 2; i++)
    {
        double angle = -math_det::TWO_PI_D * (double)i / (double)FFT_N;
        tbl.cos_tbl[i] = (float)math_det::cos_d(angle);
        tbl.sin_tbl[i] = (float)math_det::sin_d(angle);
    }
    for (usz i = 0; i < FFT_N; i++)
    {
        usz x = i;
        usz r = 0;
        for (usz b = 0; b < FFT_LOG2; b++)
        {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        tbl.bitrev[i] = (ushort)r;
    }
}

/// Complex in-place radix-2 Cooley-Tukey FFT/IFFT with SIMD128 vector butterflies
/// for stages with half-size >= 4.
fn void complex_fft(FftTables* tbl, float* re, float* im, bool inverse)
{
    // Bit-reversed permutation
    for (usz i = 0; i < FFT_N; i++)
    {
        usz j = (usz)tbl.bitrev[i];
        if (i < j)
        {
            float tr = re[i];
            float ti = im[i];
            re[i] = re[j];
            im[i] = im[j];
            re[j] = tr;
            im[j] = ti;
        }
    }

    float sign = inverse ? -1.0f : 1.0f;

    // Stage 0 (half = 1) and Stage 1 (half = 2): scalar butterflies
    for (usz base = 0; base < FFT_N; base += 2)
    {
        float ur = re[base];
        float ui = im[base];
        float vr = re[base + 1];
        float vi = im[base + 1];
        re[base] = ur + vr;
        im[base] = ui + vi;
        re[base + 1] = ur - vr;
        im[base + 1] = ui - vi;
    }

    for (usz base = 0; base < FFT_N; base += 4)
    {
        // k = 0: twiddle (1, 0)
        float u0r = re[base];
        float u0i = im[base];
        float v0r = re[base + 2];
        float v0i = im[base + 2];
        re[base] = u0r + v0r;
        im[base] = u0i + v0i;
        re[base + 2] = u0r - v0r;
        im[base + 2] = u0i - v0i;

        // k = 1: twiddle (0, -1 * sign)
        float u1r = re[base + 1];
        float u1i = im[base + 1];
        float x1r = re[base + 3];
        float x1i = im[base + 3];
        float v1r = sign * x1i;
        float v1i = -sign * x1r;
        re[base + 1] = u1r + v1r;
        im[base + 1] = u1i + v1i;
        re[base + 3] = u1r - v1r;
        im[base + 3] = u1i - v1i;
    }

    // Stages 2..8 (half = 4, 8, 16, 32, 64, 128, 256): 4-wide SIMD128 butterflies
    usz half = 4;
    usz step = FFT_N / 8; // stride in twiddle table = 64 down to 1
    while (half < FFT_N)
    {
        usz size = half << 1;
        for (usz base = 0; base < FFT_N; base += size)
        {
            for (usz k = 0; k < half; k += 4)
            {
                usz tw0 = k * step;
                usz tw1 = (k + 1) * step;
                usz tw2 = (k + 2) * step;
                usz tw3 = (k + 3) * step;

                float[<4>] wr = { tbl.cos_tbl[tw0], tbl.cos_tbl[tw1], tbl.cos_tbl[tw2], tbl.cos_tbl[tw3] };
                float[<4>] wi = { tbl.sin_tbl[tw0] * sign, tbl.sin_tbl[tw1] * sign, tbl.sin_tbl[tw2] * sign, tbl.sin_tbl[tw3] * sign };

                usz idx_u = base + k;
                usz idx_v = idx_u + half;

                float[<4>] ur = { re[idx_u], re[idx_u + 1], re[idx_u + 2], re[idx_u + 3] };
                float[<4>] ui = { im[idx_u], im[idx_u + 1], im[idx_u + 2], im[idx_u + 3] };
                float[<4>] xr = { re[idx_v], re[idx_v + 1], re[idx_v + 2], re[idx_v + 3] };
                float[<4>] xi = { im[idx_v], im[idx_v + 1], im[idx_v + 2], im[idx_v + 3] };

                float[<4>] vr = xr * wr - xi * wi;
                float[<4>] vi = xr * wi + xi * wr;

                float[<4>] out_ur = ur + vr;
                float[<4>] out_ui = ui + vi;
                float[<4>] out_vr = ur - vr;
                float[<4>] out_vi = ui - vi;

                for (usz lane = 0; lane < 4; lane++)
                {
                    re[idx_u + lane] = out_ur[lane];
                    im[idx_u + lane] = out_ui[lane];
                    re[idx_v + lane] = out_vr[lane];
                    im[idx_v + lane] = out_vi[lane];
                }
            }
        }
        half = size;
        step >>= 1;
    }

    if (inverse)
    {
        float inv_n = 1.0f / (float)FFT_N;
        float[<4>] scale = { inv_n, inv_n, inv_n, inv_n };
        for (usz i = 0; i < FFT_N; i += 4)
        {
            float[<4>] vr = { re[i], re[i + 1], re[i + 2], re[i + 3] };
            float[<4>] vi = { im[i], im[i + 1], im[i + 2], im[i + 3] };
            vr *= scale;
            vi *= scale;
            for (usz lane = 0; lane < 4; lane++)
            {
                re[i + lane] = vr[lane];
                im[i + lane] = vi[lane];
            }
        }
    }
}
