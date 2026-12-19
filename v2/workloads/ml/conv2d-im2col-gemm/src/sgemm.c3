module sgemm;
import im2col;

const uint BLOCK_M = 32;
const uint BLOCK_K = 64;
const uint BLOCK_N = 64;

// Packs a (mc x kc) slice of A in MR=4 panel format: [mc/4][kc][4]
fn void pack_a_panel(float* a, uint lda, uint mc, uint kc, float* pack_a)
{
    uint idx = 0;
    uint i = 0;
    while (i + 4 <= mc)
    {
        float* a0 = a + (i + 0) * lda;
        float* a1 = a + (i + 1) * lda;
        float* a2 = a + (i + 2) * lda;
        float* a3 = a + (i + 3) * lda;
        for (uint k = 0; k < kc; k++)
        {
            pack_a[idx + 0] = a0[k];
            pack_a[idx + 1] = a1[k];
            pack_a[idx + 2] = a2[k];
            pack_a[idx + 3] = a3[k];
            idx += 4;
        }
        i += 4;
    }
    if (i < mc)
    {
        uint rem = mc - i;
        for (uint k = 0; k < kc; k++)
        {
            for (uint r = 0; r < 4; r++)
            {
                pack_a[idx + r] = (r < rem) ? a[(i + r) * lda + k] : 0.0f;
            }
            idx += 4;
        }
    }
}

// Packs a (kc x nc) slice of B in NR=4 panel format: [nc/4][kc][4]
fn void pack_b_panel(float* b, uint ldb, uint kc, uint nc, float* pack_b)
{
    uint idx = 0;
    uint j = 0;
    while (j + 4 <= nc)
    {
        for (uint k = 0; k < kc; k++)
        {
            float* bk = b + k * ldb + j;
            pack_b[idx + 0] = bk[0];
            pack_b[idx + 1] = bk[1];
            pack_b[idx + 2] = bk[2];
            pack_b[idx + 3] = bk[3];
            idx += 4;
        }
        j += 4;
    }
    if (j < nc)
    {
        uint rem = nc - j;
        for (uint k = 0; k < kc; k++)
        {
            float* bk = b + k * ldb + j;
            for (uint c = 0; c < 4; c++)
            {
                pack_b[idx + c] = (c < rem) ? bk[c] : 0.0f;
            }
            idx += 4;
        }
    }
}

// 4x4 SIMD128 micro-kernel: C[4x4] += pack_a[kc][4] * pack_b[kc][4]
fn void microkernel_4x4_simd(
    float* pa,
    float* pb,
    uint kc,
    float* c,
    uint ldc,
    uint mr,
    uint nr
)
{
    float[<4>] acc0 = { 0.0f, 0.0f, 0.0f, 0.0f };
    float[<4>] acc1 = { 0.0f, 0.0f, 0.0f, 0.0f };
    float[<4>] acc2 = { 0.0f, 0.0f, 0.0f, 0.0f };
    float[<4>] acc3 = { 0.0f, 0.0f, 0.0f, 0.0f };

    for (uint k = 0; k < kc; k++)
    {
        float* a_k = pa + k * 4;
        float* b_k = pb + k * 4;
        float[<4>] bv = { b_k[0], b_k[1], b_k[2], b_k[3] };

        float[<4>] a0 = { a_k[0], a_k[0], a_k[0], a_k[0] };
        float[<4>] a1 = { a_k[1], a_k[1], a_k[1], a_k[1] };
        float[<4>] a2 = { a_k[2], a_k[2], a_k[2], a_k[2] };
        float[<4>] a3 = { a_k[3], a_k[3], a_k[3], a_k[3] };

        acc0 += a0 * bv;
        acc1 += a1 * bv;
        acc2 += a2 * bv;
        acc3 += a3 * bv;
    }

    if (mr == 4 && nr == 4)
    {
        for (uint col = 0; col < 4; col++)
        {
            c[0 * ldc + col] += acc0[col];
            c[1 * ldc + col] += acc1[col];
            c[2 * ldc + col] += acc2[col];
            c[3 * ldc + col] += acc3[col];
        }
        return;
    }

    float[<4>][4] rows = { acc0, acc1, acc2, acc3 };
    for (uint r = 0; r < mr; r++)
    {
        for (uint col = 0; col < nr; col++)
        {
            c[r * ldc + col] += rows[r][col];
        }
    }
}

// Blocked SIMD128 SGEMM: C[m x n] = A[m x k] * B[k x n] + bias[m], optional ReLU.
fn void sgemm_blocked_bias_relu(
    float* a,
    float* b,
    float* bias,
    float* c,
    uint m,
    uint n,
    uint k,
    bool relu,
    float* pack_a,
    float* pack_b
)
{
    for (uint i = 0; i < m; i++)
    {
        float bv = bias[i];
        float* ci = c + i * n;
        for (uint j = 0; j < n; j++)
        {
            ci[j] = bv;
        }
    }

    for (uint jc = 0; jc < n; jc += BLOCK_N)
    {
        uint nc = (jc + BLOCK_N <= n) ? BLOCK_N : (n - jc);
        for (uint kc_off = 0; kc_off < k; kc_off += BLOCK_K)
        {
            uint kc = (kc_off + BLOCK_K <= k) ? BLOCK_K : (k - kc_off);
            pack_b_panel(b + kc_off * n + jc, n, kc, nc, pack_b);

            for (uint ic = 0; ic < m; ic += BLOCK_M)
            {
                uint mc = (ic + BLOCK_M <= m) ? BLOCK_M : (m - ic);
                pack_a_panel(a + ic * k + kc_off, k, mc, kc, pack_a);

                uint np_strips = (nc + 3) / 4;
                uint mp_strips = (mc + 3) / 4;

                for (uint jp = 0; jp < np_strips; jp++)
                {
                    uint nr = (jp * 4 + 4 <= nc) ? 4 : (nc - jp * 4);
                    float* pb = pack_b + jp * kc * 4;
                    for (uint ip = 0; ip < mp_strips; ip++)
                    {
                        uint mr = (ip * 4 + 4 <= mc) ? 4 : (mc - ip * 4);
                        float* pa = pack_a + ip * kc * 4;
                        float* c_tile = c + (ic + ip * 4) * n + (jc + jp * 4);
                        microkernel_4x4_simd(pa, pb, kc, c_tile, n, mr, nr);
                    }
                }
            }
        }
    }

    if (relu)
    {
        uint total = m * n;
        uint i = 0;
        float[<4>] zero = { 0.0f, 0.0f, 0.0f, 0.0f };
        while (i + 4 <= total)
        {
            float[<4>] v = { c[i], c[i + 1], c[i + 2], c[i + 3] };
            float[<4>] mask = {
                v[0] > zero[0] ? v[0] : 0.0f,
                v[1] > zero[1] ? v[1] : 0.0f,
                v[2] > zero[2] ? v[2] : 0.0f,
                v[3] > zero[3] ? v[3] : 0.0f
            };
            c[i + 0] = mask[0];
            c[i + 1] = mask[1];
            c[i + 2] = mask[2];
            c[i + 3] = mask[3];
            i += 4;
        }
        while (i < total)
        {
            if (c[i] < 0.0f) c[i] = 0.0f;
            i++;
        }
    }
}

fn void conv2d_im2col_sgemm(
    float* src,
    float* weights,
    float* bias,
    im2col::Conv2DParams* p,
    float* dst,
    float* col_buf,
    float* pack_a,
    float* pack_b
)
{
    uint h_out = im2col::calc_out_h(p);
    uint w_out = im2col::calc_out_w(p);
    uint hw_out = h_out * w_out;
    uint c_in_g = p.c_in / p.groups;
    uint c_out_g = p.c_out / p.groups;
    uint k_dim = c_in_g * p.kh * p.kw;

    for (uint g = 0; g < p.groups; g++)
    {
        im2col::im2col_group(src, p, g, h_out, w_out, col_buf);
        float* w_g = weights + g * c_out_g * k_dim;
        float* b_g = bias + g * c_out_g;
        float* d_g = dst + g * c_out_g * hw_out;
        sgemm_blocked_bias_relu(w_g, col_buf, b_g, d_g, c_out_g, hw_out, k_dim, p.relu, pack_a, pack_b);
    }
}
