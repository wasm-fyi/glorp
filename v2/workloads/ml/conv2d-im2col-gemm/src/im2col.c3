module im2col;

struct Conv2DParams
{
    uint c_in;
    uint c_out;
    uint h_in;
    uint w_in;
    uint kh;
    uint kw;
    uint stride_h;
    uint stride_w;
    uint pad_h;
    uint pad_w;
    uint dil_h;
    uint dil_w;
    uint groups;
    bool relu;
}

fn uint calc_out_h(Conv2DParams* p) @inline
{
    uint eff_kh = p.dil_h * (p.kh - 1) + 1;
    return (p.h_in + 2 * p.pad_h - eff_kh) / p.stride_h + 1;
}

fn uint calc_out_w(Conv2DParams* p) @inline
{
    uint eff_kw = p.dil_w * (p.kw - 1) + 1;
    return (p.w_in + 2 * p.pad_w - eff_kw) / p.stride_w + 1;
}

// Unfolds one group of NCHW input `src` into `col` of shape [c_in_g * kh * kw, h_out * w_out].
fn void im2col_group(
    float* src,
    Conv2DParams* p,
    uint group_idx,
    uint h_out,
    uint w_out,
    float* col
)
{
    uint c_in_g = p.c_in / p.groups;
    uint c_base = group_idx * c_in_g;
    uint hw_in = p.h_in * p.w_in;
    uint hw_out = h_out * w_out;
    uint k_total = c_in_g * p.kh * p.kw;

    for (uint k_idx = 0; k_idx < k_total; k_idx++)
    {
        uint kw_i = k_idx % p.kw;
        uint tmp = k_idx / p.kw;
        uint kh_i = tmp % p.kh;
        uint c_local = tmp / p.kh;

        float* src_ch = src + (c_base + c_local) * hw_in;
        float* dst_row = col + k_idx * hw_out;

        int h_off = (int)(kh_i * p.dil_h) - (int)p.pad_h;
        int w_off = (int)(kw_i * p.dil_w) - (int)p.pad_w;

        for (uint oh = 0; oh < h_out; oh++)
        {
            int ih = (int)(oh * p.stride_h) + h_off;
            float* dst_oh = dst_row + oh * w_out;
            if (ih < 0 || ih >= (int)p.h_in)
            {
                for (uint ow = 0; ow < w_out; ow++)
                {
                    dst_oh[ow] = 0.0f;
                }
                continue;
            }

            float* src_row = src_ch + (uint)ih * p.w_in;
            for (uint ow = 0; ow < w_out; ow++)
            {
                int iw = (int)(ow * p.stride_w) + w_off;
                if (iw >= 0 && iw < (int)p.w_in)
                {
                    dst_oh[ow] = src_row[(uint)iw];
                }
                else
                {
                    dst_oh[ow] = 0.0f;
                }
            }
        }
    }
}

// Reference direct 7-loop Conv2D for known-answer testing.
fn void direct_conv2d_ref(
    float* src,
    float* weights,
    float* bias,
    Conv2DParams* p,
    float* dst
)
{
    uint h_out = calc_out_h(p);
    uint w_out = calc_out_w(p);
    uint c_in_g = p.c_in / p.groups;
    uint c_out_g = p.c_out / p.groups;
    uint hw_in = p.h_in * p.w_in;
    uint hw_out = h_out * w_out;

    for (uint g = 0; g < p.groups; g++)
    {
        for (uint oc_l = 0; oc_l < c_out_g; oc_l++)
        {
            uint oc = g * c_out_g + oc_l;
            float b = bias[oc];
            float* w_oc = weights + oc * (c_in_g * p.kh * p.kw);
            float* d_oc = dst + oc * hw_out;

            for (uint oh = 0; oh < h_out; oh++)
            {
                for (uint ow = 0; ow < w_out; ow++)
                {
                    float acc = b;
                    for (uint ic_l = 0; ic_l < c_in_g; ic_l++)
                    {
                        uint ic = g * c_in_g + ic_l;
                        float* s_ic = src + ic * hw_in;
                        float* w_ic = w_oc + ic_l * (p.kh * p.kw);

                        for (uint kh_i = 0; kh_i < p.kh; kh_i++)
                        {
                            int ih = (int)(oh * p.stride_h + kh_i * p.dil_h) - (int)p.pad_h;
                            if (ih < 0 || ih >= (int)p.h_in) continue;
                            for (uint kw_i = 0; kw_i < p.kw; kw_i++)
                            {
                                int iw = (int)(ow * p.stride_w + kw_i * p.dil_w) - (int)p.pad_w;
                                if (iw < 0 || iw >= (int)p.w_in) continue;
                                acc += w_ic[kh_i * p.kw + kw_i] * s_ic[(uint)ih * p.w_in + (uint)iw];
                            }
                        }
                    }
                    if (p.relu && acc < 0.0f) acc = 0.0f;
                    d_oc[oh * w_out + ow] = acc;
                }
            }
        }
    }
}
