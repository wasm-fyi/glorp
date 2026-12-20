module conv_ref;
import winograd_types;

fn void direct_conv3x3_s1_ref(
    float* src,
    float* weights,
    float* bias,
    winograd_types::WinoLayerConfig* cfg,
    float* dst
)
{
    uint h_out = winograd_types::calc_out_h(cfg);
    uint w_out = winograd_types::calc_out_w(cfg);
    uint hw_in = cfg.h_in * cfg.w_in;
    uint hw_out = h_out * w_out;

    for (uint oc = 0; oc < cfg.c_out; oc++)
    {
        float b = bias[oc];
        float* w_oc = weights + oc * cfg.c_in * 9;
        float* d_oc = dst + oc * hw_out;

        for (uint oh = 0; oh < h_out; oh++)
        {
            for (uint ow = 0; ow < w_out; ow++)
            {
                float acc = b;
                for (uint ic = 0; ic < cfg.c_in; ic++)
                {
                    float* s_ic = src + ic * hw_in;
                    float* w_ic = w_oc + ic * 9;

                    for (uint kr = 0; kr < 3; kr++)
                    {
                        int ih = (int)(oh + kr) - (int)cfg.pad_h;
                        if (ih < 0 || ih >= (int)cfg.h_in) continue;
                        for (uint kc = 0; kc < 3; kc++)
                        {
                            int iw = (int)(ow + kc) - (int)cfg.pad_w;
                            if (iw < 0 || iw >= (int)cfg.w_in) continue;
                            acc += w_ic[kr * 3 + kc] * s_ic[(uint)ih * cfg.w_in + (uint)iw];
                        }
                    }
                }
                if (cfg.relu && acc < 0.0f) acc = 0.0f;
                d_oc[oh * w_out + ow] = acc;
            }
        }
    }
}
