module hiz;
import gbuffer;

const int MAX_MIP = 7;

struct HiZPyramid {
    int[MAX_MIP + 1] mip_w;
    int[MAX_MIP + 1] mip_h;
    int[MAX_MIP + 1] mip_offset;
    float[32768] data; // Total texels across all mips = 128*96 + 64*48 + ... ~= 16395
}

fn float min4_f(float a, float b, float c, float d) @inline
{
    float m1 = a < b ? a : b;
    float m2 = c < d ? c : d;
    return m1 < m2 ? m1 : m2;
}

fn void build_hiz_pyramid(HiZPyramid* hz, gbuffer::GBuffer* gb)
{
    int w = gbuffer::IMG_W;
    int h = gbuffer::IMG_H;
    int off = 0;

    hz.mip_w[0] = w;
    hz.mip_h[0] = h;
    hz.mip_offset[0] = 0;

    for (int i = 0; i < gbuffer::PIXELS; i++)
    {
        hz.data[i] = gb.depth[i];
    }
    off += w * h;

    for (int lvl = 1; lvl <= MAX_MIP; lvl++)
    {
        int pw = w;
        int ph = h;
        int poff = hz.mip_offset[lvl - 1];
        w = pw > 1 ? (pw >> 1) : 1;
        h = ph > 1 ? (ph >> 1) : 1;
        hz.mip_w[lvl] = w;
        hz.mip_h[lvl] = h;
        hz.mip_offset[lvl] = off;

        for (int y = 0; y < h; y++)
        {
            int y0 = y * 2;
            int y1 = (y0 + 1 < ph) ? (y0 + 1) : (ph - 1);
            for (int x = 0; x < w; x++)
            {
                int x0 = x * 2;
                int x1 = (x0 + 1 < pw) ? (x0 + 1) : (pw - 1);
                float d00 = hz.data[poff + y0 * pw + x0];
                float d10 = hz.data[poff + y0 * pw + x1];
                float d01 = hz.data[poff + y1 * pw + x0];
                float d11 = hz.data[poff + y1 * pw + x1];
                hz.data[off + y * w + x] = min4_f(d00, d10, d01, d11);
            }
        }
        off += w * h;
    }
}

fn float sample_hiz(HiZPyramid* hz, int mip, int cx, int cy) @inline
{
    int w = hz.mip_w[mip];
    int h = hz.mip_h[mip];
    if (cx < 0) cx = 0;
    if (cx >= w) cx = w - 1;
    if (cy < 0) cy = 0;
    if (cy >= h) cy = h - 1;
    return hz.data[hz.mip_offset[mip] + cy * w + cx];
}
