module winograd_gemm_out;
import winograd_types;

// Executes 16 independent batched GEMMs M[p][c_out][num_tiles] = U[p] * V[p]
// using a 4x4 float[<4>] SIMD128 micro-kernel on packed U and V strips.
fn void batched_spectral_gemm_f23(
    float* u_packed,
    float* v_packed,
    uint c_out,
    uint c_in,
    uint num_tiles,
    float* m_buf
)
{
    uint oc_strips = (c_out + 3) / 4;
    uint oc_padded = oc_strips * 4;
    uint tile_strips = (num_tiles + 3) / 4;
    uint tiles_padded = tile_strips * 4;

    uint u_plane_stride = oc_padded * c_in;
    uint v_plane_stride = tiles_padded * c_in;
    uint m_plane_stride = c_out * num_tiles;

    for (uint p = 0; p < 16; p++)
    {
        float* up = u_packed + p * u_plane_stride;
        float* vp = v_packed + p * v_plane_stride;
        float* mp = m_buf + p * m_plane_stride;

        for (uint ts = 0; ts < tile_strips; ts++)
        {
            uint t_base = ts * 4;
            uint nr = (t_base + 4 <= num_tiles) ? 4 : (num_tiles - t_base);
            float* v_strip = vp + ts * (c_in * 4);

            for (uint os = 0; os < oc_strips; os++)
            {
                uint oc_base = os * 4;
                uint mr = (oc_base + 4 <= c_out) ? 4 : (c_out - oc_base);
                float* u_strip = up + os * (c_in * 4);

                float[<4>] acc0 = { 0.0f, 0.0f, 0.0f, 0.0f };
                float[<4>] acc1 = { 0.0f, 0.0f, 0.0f, 0.0f };
                float[<4>] acc2 = { 0.0f, 0.0f, 0.0f, 0.0f };
                float[<4>] acc3 = { 0.0f, 0.0f, 0.0f, 0.0f };

                for (uint ic = 0; ic < c_in; ic++)
                {
                    float* uk = u_strip + ic * 4;
                    float* vk = v_strip + ic * 4;
                    float[<4>] vv = { vk[0], vk[1], vk[2], vk[3] };
                    float[<4>] u0 = { uk[0], uk[0], uk[0], uk[0] };
                    float[<4>] u1 = { uk[1], uk[1], uk[1], uk[1] };
                    float[<4>] u2 = { uk[2], uk[2], uk[2], uk[2] };
                    float[<4>] u3 = { uk[3], uk[3], uk[3], uk[3] };

                    acc0 += u0 * vv;
                    acc1 += u1 * vv;
                    acc2 += u2 * vv;
                    acc3 += u3 * vv;
                }

                if (mr == 4 && nr == 4)
                {
                    for (uint col = 0; col < 4; col++)
                    {
                        mp[(oc_base + 0) * num_tiles + t_base + col] = acc0[col];
                        mp[(oc_base + 1) * num_tiles + t_base + col] = acc1[col];
                        mp[(oc_base + 2) * num_tiles + t_base + col] = acc2[col];
                        mp[(oc_base + 3) * num_tiles + t_base + col] = acc3[col];
                    }
                }
                else
                {
                    float[<4>][4] rows = { acc0, acc1, acc2, acc3 };
                    for (uint r = 0; r < mr; r++)
                    {
                        for (uint col = 0; col < nr; col++)
                        {
                            mp[(oc_base + r) * num_tiles + t_base + col] = rows[r][col];
                        }
                    }
                }
            }
        }
    }
}

// Inverse Winograd transform Y = A^T * M * A + bias (+ optional ReLU),
// scattering 2x2 output tiles back to NCHW output tensor.
fn void transform_output_f23(
    float* m_buf,
    float* bias,
    winograd_types::WinoLayerConfig* cfg,
    float* dst
)
{
    uint h_out = winograd_types::calc_out_h(cfg);
    uint w_out = winograd_types::calc_out_w(cfg);
    uint ty_cnt = winograd_types::calc_tiles_y(h_out);
    uint tx_cnt = winograd_types::calc_tiles_x(w_out);
    uint num_tiles = ty_cnt * tx_cnt;
    uint m_plane_stride = cfg.c_out * num_tiles;
    uint hw_out = h_out * w_out;

    for (uint oc = 0; oc < cfg.c_out; oc++)
    {
        float bv = bias[oc];
        float* dst_ch = dst + oc * hw_out;
        uint oc_off = oc * num_tiles;

        for (uint ty = 0; ty < ty_cnt; ty++)
        {
            uint oh0 = ty * 2;
            uint oh1 = oh0 + 1;
            bool has_r1 = (oh1 < h_out);

            for (uint tx = 0; tx < tx_cnt; tx++)
            {
                uint ow0 = tx * 2;
                uint ow1 = ow0 + 1;
                bool has_c1 = (ow1 < w_out);
                uint t_off = oc_off + ty * tx_cnt + tx;

                float[<4>] m0 = {
                    m_buf[0 * m_plane_stride + t_off],
                    m_buf[1 * m_plane_stride + t_off],
                    m_buf[2 * m_plane_stride + t_off],
                    m_buf[3 * m_plane_stride + t_off]
                };
                float[<4>] m1 = {
                    m_buf[4 * m_plane_stride + t_off],
                    m_buf[5 * m_plane_stride + t_off],
                    m_buf[6 * m_plane_stride + t_off],
                    m_buf[7 * m_plane_stride + t_off]
                };
                float[<4>] m2 = {
                    m_buf[8 * m_plane_stride + t_off],
                    m_buf[9 * m_plane_stride + t_off],
                    m_buf[10 * m_plane_stride + t_off],
                    m_buf[11 * m_plane_stride + t_off]
                };
                float[<4>] m3 = {
                    m_buf[12 * m_plane_stride + t_off],
                    m_buf[13 * m_plane_stride + t_off],
                    m_buf[14 * m_plane_stride + t_off],
                    m_buf[15 * m_plane_stride + t_off]
                };

                // s = A^T * M (2 x 4)
                float[<4>] s0 = m0 + m1 + m2;
                float[<4>] s1 = m1 - m2 - m3;

                // Y = s * A (2 x 2)
                float y00 = (s0[0] + s0[1] + s0[2]) + bv;
                float y01 = (s0[1] - s0[2] - s0[3]) + bv;
                float y10 = (s1[0] + s1[1] + s1[2]) + bv;
                float y11 = (s1[1] - s1[2] - s1[3]) + bv;

                if (cfg.relu)
                {
                    if (y00 < 0.0f) y00 = 0.0f;
                    if (y01 < 0.0f) y01 = 0.0f;
                    if (y10 < 0.0f) y10 = 0.0f;
                    if (y11 < 0.0f) y11 = 0.0f;
                }

                dst_ch[oh0 * w_out + ow0] = y00;
                if (has_c1) dst_ch[oh0 * w_out + ow1] = y01;
                if (has_r1)
                {
                    dst_ch[oh1 * w_out + ow0] = y10;
                    if (has_c1) dst_ch[oh1 * w_out + ow1] = y11;
                }
            }
        }
    }
}
