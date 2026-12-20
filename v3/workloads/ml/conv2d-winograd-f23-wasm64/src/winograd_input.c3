module winograd_input;
import winograd_types;

// Transforms 4x4 overlapping input patches (stride 2) via V = B^T * d * B
// using float[<4>] SIMD128 arithmetic, and stores directly into packed strip layout:
// v_packed[p * tiles_padded * c_in + (tile / 4) * (c_in * 4) + ic * 4 + (tile % 4)]
fn void transform_input_f23(
    float* src,
    winograd_types::WinoLayerConfig* cfg,
    float* v_packed
)
{
    uint h_out = winograd_types::calc_out_h(cfg);
    uint w_out = winograd_types::calc_out_w(cfg);
    uint ty_cnt = winograd_types::calc_tiles_y(h_out);
    uint tx_cnt = winograd_types::calc_tiles_x(w_out);
    uint num_tiles = ty_cnt * tx_cnt;
    uint tile_strips = (num_tiles + 3) / 4;
    uint tiles_padded = tile_strips * 4;
    uint plane_stride = tiles_padded * cfg.c_in;
    uint hw_in = cfg.h_in * cfg.w_in;

    if (tiles_padded > num_tiles)
    {
        for (uint p = 0; p < 16; p++)
        {
            float* vp = v_packed + p * plane_stride + (tile_strips - 1) * (cfg.c_in * 4);
            for (uint i = 0; i < cfg.c_in * 4; i++) vp[i] = 0.0f;
        }
    }

    for (uint ty = 0; ty < ty_cnt; ty++)
    {
        int ih0 = (int)(ty * 2) - (int)cfg.pad_h;
        for (uint tx = 0; tx < tx_cnt; tx++)
        {
            int iw0 = (int)(tx * 2) - (int)cfg.pad_w;
            uint tile_idx = ty * tx_cnt + tx;
            uint strip = tile_idx / 4;
            uint lane = tile_idx % 4;
            uint inner_off = strip * (cfg.c_in * 4) + lane;

            bool interior = (ih0 >= 0 && ih0 + 3 < (int)cfg.h_in && iw0 >= 0 && iw0 + 3 < (int)cfg.w_in);

            for (uint ic = 0; ic < cfg.c_in; ic++)
            {
                float* ch = src + ic * hw_in;
                float[<4>] d0;
                float[<4>] d1;
                float[<4>] d2;
                float[<4>] d3;

                if (interior)
                {
                    float* r0 = ch + (uint)ih0 * cfg.w_in + (uint)iw0;
                    float* r1 = r0 + cfg.w_in;
                    float* r2 = r1 + cfg.w_in;
                    float* r3 = r2 + cfg.w_in;
                    d0 = { r0[0], r0[1], r0[2], r0[3] };
                    d1 = { r1[0], r1[1], r1[2], r1[3] };
                    d2 = { r2[0], r2[1], r2[2], r2[3] };
                    d3 = { r3[0], r3[1], r3[2], r3[3] };
                }
                else
                {
                    float[4][4] patch;
                    for (uint pr = 0; pr < 4; pr++)
                    {
                        int ih = ih0 + (int)pr;
                        if (ih < 0 || ih >= (int)cfg.h_in)
                        {
                            patch[pr] = { 0.0f, 0.0f, 0.0f, 0.0f };
                        }
                        else
                        {
                            float* srow = ch + (uint)ih * cfg.w_in;
                            for (uint pc = 0; pc < 4; pc++)
                            {
                                int iw = iw0 + (int)pc;
                                patch[pr][pc] = (iw >= 0 && iw < (int)cfg.w_in) ? srow[(uint)iw] : 0.0f;
                            }
                        }
                    }
                    d0 = { patch[0][0], patch[0][1], patch[0][2], patch[0][3] };
                    d1 = { patch[1][0], patch[1][1], patch[1][2], patch[1][3] };
                    d2 = { patch[2][0], patch[2][1], patch[2][2], patch[2][3] };
                    d3 = { patch[3][0], patch[3][1], patch[3][2], patch[3][3] };
                }

                // Step 1: t = B^T * d (vectorized across 4 columns!)
                float[<4>] t0 = d0 - d2;
                float[<4>] t1 = d1 + d2;
                float[<4>] t2 = d2 - d1;
                float[<4>] t3 = d1 - d3;

                // Step 2: Transpose 4x4 (t0..t3) -> columns (c0..c3), then V = (B^T * t^T)^T
                float[<4>] c0 = { t0[0], t1[0], t2[0], t3[0] };
                float[<4>] c1 = { t0[1], t1[1], t2[1], t3[1] };
                float[<4>] c2 = { t0[2], t1[2], t2[2], t3[2] };
                float[<4>] c3 = { t0[3], t1[3], t2[3], t3[3] };

                float[<4>] v_c0 = c0 - c2;
                float[<4>] v_c1 = c1 + c2;
                float[<4>] v_c2 = c2 - c1;
                float[<4>] v_c3 = c1 - c3;

                uint dst_off = inner_off + ic * 4;
                for (uint r = 0; r < 4; r++)
                {
                    v_packed[(r * 4 + 0) * plane_stride + dst_off] = v_c0[r];
                    v_packed[(r * 4 + 1) * plane_stride + dst_off] = v_c1[r];
                    v_packed[(r * 4 + 2) * plane_stride + dst_off] = v_c2[r];
                    v_packed[(r * 4 + 3) * plane_stride + dst_off] = v_c3[r];
                }
            }
        }
    }
}
