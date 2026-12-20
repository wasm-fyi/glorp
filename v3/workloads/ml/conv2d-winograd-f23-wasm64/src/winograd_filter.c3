module winograd_filter;
import winograd_types;

// Transforms 3x3 filters g[c_out][c_in][3][3] via U = G * g * G^T (4x4 per pair),
// storing directly into packed strip layout:
// u_packed[p * oc_padded * c_in + (oc / 4) * (c_in * 4) + ic * 4 + (oc % 4)]
// for p in [0..15], enabling contiguous SIMD128 micro-kernel loads.
fn void transform_filters_f23(
    float* weights,
    uint c_out,
    uint c_in,
    float* u_packed
)
{
    uint oc_strips = (c_out + 3) / 4;
    uint oc_padded = oc_strips * 4;
    uint plane_stride = oc_padded * c_in;

    // Zero pad tail strips if c_out is not a multiple of 4
    if (oc_padded > c_out)
    {
        for (uint p = 0; p < 16; p++)
        {
            float* up = u_packed + p * plane_stride + (oc_strips - 1) * (c_in * 4);
            for (uint i = 0; i < c_in * 4; i++) up[i] = 0.0f;
        }
    }

    for (uint oc = 0; oc < c_out; oc++)
    {
        uint strip = oc / 4;
        uint lane = oc % 4;

        for (uint ic = 0; ic < c_in; ic++)
        {
            float* g = weights + (oc * c_in + ic) * 9;
            float g00 = g[0]; float g01 = g[1]; float g02 = g[2];
            float g10 = g[3]; float g11 = g[4]; float g12 = g[5];
            float g20 = g[6]; float g21 = g[7]; float g22 = g[8];

            // T = G * g (4x3)
            float[<4>] col0 = {
                g00,
                0.5f * (g00 + g10 + g20),
                0.5f * (g00 - g10 + g20),
                g20
            };
            float[<4>] col1 = {
                g01,
                0.5f * (g01 + g11 + g21),
                0.5f * (g01 - g11 + g21),
                g21
            };
            float[<4>] col2 = {
                g02,
                0.5f * (g02 + g12 + g22),
                0.5f * (g02 - g12 + g22),
                g22
            };

            // U = T * G^T (4x4) computed vector-wise across all 4 rows simultaneously
            float[<4>] u_c0 = col0;
            float[<4>] u_c1 = 0.5f * (col0 + col1 + col2);
            float[<4>] u_c2 = 0.5f * (col0 - col1 + col2);
            float[<4>] u_c3 = col2;

            uint inner_off = strip * (c_in * 4) + ic * 4 + lane;
            for (uint r = 0; r < 4; r++)
            {
                u_packed[(r * 4 + 0) * plane_stride + inner_off] = u_c0[r];
                u_packed[(r * 4 + 1) * plane_stride + inner_off] = u_c1[r];
                u_packed[(r * 4 + 2) * plane_stride + inner_off] = u_c2[r];
                u_packed[(r * 4 + 3) * plane_stride + inner_off] = u_c3[r];
            }
        }
    }
}
