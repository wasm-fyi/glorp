module metrics;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double LN2 = 0.69314718055994530942;
enum double INV_LN10 = 0.43429448190325182765;
enum double PSNR_INF_DB = 99.99;

double eval_log10(double x) {
    if (x <= 0.0) return -999.0;
    int exp2 = 0;
    while (x >= 2.0) { x *= 0.5; exp2++; }
    while (x < 1.0) { x *= 2.0; exp2--; }
    // Reduce into [sqrt(0.5), sqrt(2)] for rapid convergence
    if (x > 1.4142135623730951) {
        x *= 0.5;
        exp2++;
    }
    double u = (x - 1.0) / (x + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = u;
    for (int k = 1; k <= 9; k++) {
        term *= u2;
        sum += term / cast(double)(2 * k + 1);
    }
    double ln_val = 2.0 * sum + cast(double)exp2 * LN2;
    return ln_val * INV_LN10;
}

struct PlaneMetrics {
    ulong sse;
    ulong samples;
    double mse;
    double psnr_db;
    ulong worst_block_sse;
    ushort worst_bx;
    ushort worst_by;
}

struct FrameQualityReport {
    PlaneMetrics y;
    PlaneMetrics u;
    PlaneMetrics v;
    double yuv_psnr_db;
    double combined_psnr_db;
}

PlaneMetrics evaluate_plane_u8(
    const(ubyte)* ref_p, uint ref_stride,
    const(ubyte)* dist_p, uint dist_stride,
    uint width, uint height, uint blk_size, double peak
) {
    PlaneMetrics m;
    m.sse = 0;
    m.samples = cast(ulong)width * cast(ulong)height;
    m.worst_block_sse = 0;
    m.worst_bx = 0;
    m.worst_by = 0;

    for (uint by = 0; by < height; by += blk_size) {
        uint bh = (by + blk_size <= height) ? blk_size : (height - by);
        for (uint bx = 0; bx < width; bx += blk_size) {
            uint bw = (bx + blk_size <= width) ? blk_size : (width - bx);
            ulong bsse = 0;
            for (uint dy = 0; dy < bh; dy++) {
                const(ubyte)* rp = ref_p + (by + dy) * ref_stride + bx;
                const(ubyte)* dp = dist_p + (by + dy) * dist_stride + bx;
                for (uint dx = 0; dx < bw; dx++) {
                    int diff = cast(int)rp[dx] - cast(int)dp[dx];
                    bsse += cast(ulong)(diff * diff);
                }
            }
            m.sse += bsse;
            if (bsse > m.worst_block_sse) {
                m.worst_block_sse = bsse;
                m.worst_bx = cast(ushort)(bx / blk_size);
                m.worst_by = cast(ushort)(by / blk_size);
            }
        }
    }

    if (m.sse == 0 || m.samples == 0) {
        m.mse = 0.0;
        m.psnr_db = PSNR_INF_DB;
    } else {
        m.mse = cast(double)m.sse / cast(double)m.samples;
        m.psnr_db = 10.0 * eval_log10((peak * peak) / m.mse);
    }
    return m;
}

PlaneMetrics evaluate_plane_u16(
    const(ushort)* ref_p, uint ref_stride_elems,
    const(ushort)* dist_p, uint dist_stride_elems,
    uint width, uint height, uint blk_size, double peak
) {
    PlaneMetrics m;
    m.sse = 0;
    m.samples = cast(ulong)width * cast(ulong)height;
    m.worst_block_sse = 0;
    m.worst_bx = 0;
    m.worst_by = 0;

    for (uint by = 0; by < height; by += blk_size) {
        uint bh = (by + blk_size <= height) ? blk_size : (height - by);
        for (uint bx = 0; bx < width; bx += blk_size) {
            uint bw = (bx + blk_size <= width) ? blk_size : (width - bx);
            ulong bsse = 0;
            for (uint dy = 0; dy < bh; dy++) {
                const(ushort)* rp = ref_p + (by + dy) * ref_stride_elems + bx;
                const(ushort)* dp = dist_p + (by + dy) * dist_stride_elems + bx;
                for (uint dx = 0; dx < bw; dx++) {
                    long diff = cast(long)rp[dx] - cast(long)dp[dx];
                    bsse += cast(ulong)(diff * diff);
                }
            }
            m.sse += bsse;
            if (bsse > m.worst_block_sse) {
                m.worst_block_sse = bsse;
                m.worst_bx = cast(ushort)(bx / blk_size);
                m.worst_by = cast(ushort)(by / blk_size);
            }
        }
    }

    if (m.sse == 0 || m.samples == 0) {
        m.mse = 0.0;
        m.psnr_db = PSNR_INF_DB;
    } else {
        m.mse = cast(double)m.sse / cast(double)m.samples;
        m.psnr_db = 10.0 * eval_log10((peak * peak) / m.mse);
    }
    return m;
}

FrameQualityReport combine_yuv420_report(PlaneMetrics ym, PlaneMetrics um, PlaneMetrics vm, double peak) {
    FrameQualityReport rep;
    rep.y = ym;
    rep.u = um;
    rep.v = vm;
    rep.yuv_psnr_db = (6.0 * ym.psnr_db + um.psnr_db + vm.psnr_db) / 8.0;

    ulong total_sse = ym.sse + um.sse + vm.sse;
    ulong total_samples = ym.samples + um.samples + vm.samples;
    if (total_sse == 0 || total_samples == 0) {
        rep.combined_psnr_db = PSNR_INF_DB;
    } else {
        double total_mse = cast(double)total_sse / cast(double)total_samples;
        rep.combined_psnr_db = 10.0 * eval_log10((peak * peak) / total_mse);
    }
    return rep;
}
