module main;
import winograd_types;
import winograd_filter;
import winograd_input;
import winograd_gemm_out;
import conv_ref;

winograd_types::WinoWorkspace g_ws;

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

fn void run_winograd_layer(
    float* src,
    float* weights,
    float* bias,
    winograd_types::WinoLayerConfig* cfg,
    float* dst
)
{
    uint h_out = winograd_types::calc_out_h(cfg);
    uint w_out = winograd_types::calc_out_w(cfg);
    uint num_tiles = winograd_types::calc_tiles_y(h_out) * winograd_types::calc_tiles_x(w_out);

    winograd_filter::transform_filters_f23(weights, cfg.c_out, cfg.c_in, &g_ws.u_packed[0]);
    winograd_input::transform_input_f23(src, cfg, &g_ws.v_packed[0]);
    winograd_gemm_out::batched_spectral_gemm_f23(&g_ws.u_packed[0], &g_ws.v_packed[0], cfg.c_out, cfg.c_in, num_tiles, &g_ws.m_buf[0]);
    winograd_gemm_out::transform_output_f23(&g_ws.m_buf[0], bias, cfg, dst);
}

fn ulong verify_kat()
{
    // Test even, odd, and asymmetric spatial shapes with pad=1 and pad=0
    winograd_types::WinoLayerConfig[3] tests = {
        { 12, 16, 16, 16, 1, 1, true },
        { 11, 13, 15, 13, 1, 1, false },
        { 8,  10, 14, 14, 0, 0, true },
    };

    for (usz t = 0; t < 3; t++)
    {
        winograd_types::WinoLayerConfig cfg = tests[t];
        usz in_sz = (usz)cfg.c_in * cfg.h_in * cfg.w_in;
        usz w_sz = (usz)cfg.c_out * cfg.c_in * 9;
        uint h_out = winograd_types::calc_out_h(&cfg);
        uint w_out = winograd_types::calc_out_w(&cfg);
        usz out_sz = (usz)cfg.c_out * h_out * w_out;

        fill_deterministic(&g_ws.buf_a[0], in_sz, 0xF23A0000 + (ulong)t, 1.0f);
        fill_deterministic(&g_ws.weights[0], w_sz, 0xF23B0000 + (ulong)t, 0.30f);
        fill_deterministic(&g_ws.bias[0], cfg.c_out, 0xF23C0000 + (ulong)t, 0.12f);

        run_winograd_layer(&g_ws.buf_a[0], &g_ws.weights[0], &g_ws.bias[0], &cfg, &g_ws.buf_b[0]);
        conv_ref::direct_conv3x3_s1_ref(&g_ws.buf_a[0], &g_ws.weights[0], &g_ws.bias[0], &cfg, &g_ws.ref_out[0]);

        for (usz i = 0; i < out_sz; i++)
        {
            if (fabs_f(g_ws.buf_b[i] - g_ws.ref_out[i]) > 2e-4f)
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

    // Heavy 6-layer ResNet/VGG-style 3x3 stride-1 Winograd F(2x2, 3x3) backbone
    winograd_types::WinoLayerConfig[6] layers = {
        { 3,  32, 32, 32, 1, 1, true },
        { 32, 32, 32, 32, 1, 1, true },
        { 32, 64, 32, 32, 1, 1, true },
        { 64, 64, 32, 32, 1, 1, false }, // residual add after this layer
        { 64, 96, 30, 30, 1, 1, true },
        { 96, 96, 30, 30, 1, 1, true },
    };

    ulong h = 14695981039346656037;

    for (uint batch = 0; batch < 2; batch++)
    {
        fill_deterministic(&g_ws.buf_a[0], 3 * 32 * 32, 0x77700000 + (ulong)batch, 1.1f);
        float* src = &g_ws.buf_a[0];
        float* dst = &g_ws.buf_b[0];

        for (usz l = 0; l < 6; l++)
        {
            winograd_types::WinoLayerConfig cfg = layers[l];
            usz w_sz = (usz)cfg.c_out * cfg.c_in * 9;
            fill_deterministic(&g_ws.weights[0], w_sz, 0x9E3779B900 + (ulong)l * 29 + (ulong)batch * 7, 0.14f);
            fill_deterministic(&g_ws.bias[0], cfg.c_out, 0xBF58476D00 + (ulong)l * 13, 0.04f);

            if (l == 3)
            {
                // Save skip input for residual block
                usz skip_len = (usz)cfg.c_in * cfg.h_in * cfg.w_in;
                for (usz i = 0; i < skip_len; i++) g_ws.buf_skip[i] = src[i];
            }

            run_winograd_layer(src, &g_ws.weights[0], &g_ws.bias[0], &cfg, dst);

            if (l == 3)
            {
                // Residual addition + ReLU, and center-crop 32x32 -> 30x30 for stage 5
                usz res_len = (usz)cfg.c_out * cfg.h_in * cfg.w_in;
                for (usz i = 0; i < res_len; i++)
                {
                    float v = dst[i] + g_ws.buf_skip[i];
                    dst[i] = (v > 0.0f) ? v : 0.0f;
                }
                // Center-crop each channel 32x32 -> 30x30 into src buffer cleanly
                for (uint c = 0; c < cfg.c_out; c++)
                {
                    float* ch_in = dst + c * 32 * 32;
                    float* ch_out = src + c * 30 * 30;
                    for (uint r = 0; r < 30; r++)
                    {
                        for (uint col = 0; col < 30; col++)
                        {
                            ch_out[r * 30 + col] = ch_in[(r + 1) * 32 + (col + 1)];
                        }
                    }
                }
                continue;
            }

            float* tmp = src;
            src = dst;
            dst = tmp;
        }

        // Layer 5 output is in `src` (96 x 30 x 30 = 86,400 floats)
        usz final_len = 96 * 30 * 30;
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
