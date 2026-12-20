#include "edge_rasterizer.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <string.h>
#include <math.h>

namespace ass {

static constexpr int32_t SUB_Y = 8;

void RleImage::init(int32_t w, int32_t h) {
    width = w;
    height = h;
    rows = (RleRow*)glorp_calloc((size_t)h, sizeof(RleRow));
    span_cap = 2048;
    span_count = 0;
    spans = (RleSpan*)glorp_malloc((size_t)span_cap * sizeof(RleSpan));
}

void RleImage::clear() {
    memset(rows, 0, (size_t)height * sizeof(RleRow));
    span_count = 0;
}

void RleImage::push_span(int32_t y, int16_t x0, int16_t x1, uint8_t cov) {
    if (y < 0 || y >= height || x0 >= x1 || cov == 0) return;
    if (x0 < 0) x0 = 0;
    if (x1 > (int16_t)width) x1 = (int16_t)width;
    if (x0 >= x1) return;

    RleRow& row = rows[y];
    if (row.count == 0) {
        row.offset = span_count;
    } else {
        RleSpan& prev = spans[span_count - 1];
        if (prev.x1 == x0 && prev.cov == cov) {
            prev.x1 = x1;
            return;
        }
    }
    if (span_count >= span_cap) {
        span_cap *= 2;
        spans = (RleSpan*)glorp_realloc(spans, (size_t)span_cap * sizeof(RleSpan));
    }
    spans[span_count++] = RleSpan{x0, x1, cov};
    row.count++;
}

struct EdgeTable {
    Edge* edges;
    int32_t count;
    int32_t cap;
    int32_t* buckets; // size = height * SUB_Y
    int32_t num_buckets;

    void init(int32_t h) {
        cap = 1024;
        count = 0;
        edges = (Edge*)glorp_malloc((size_t)cap * sizeof(Edge));
        num_buckets = h * SUB_Y;
        buckets = (int32_t*)glorp_malloc((size_t)num_buckets * sizeof(int32_t));
        for (int32_t i = 0; i < num_buckets; i++) buckets[i] = -1;
    }

    void add_line(float x0, float y0, float x1, float y1) {
        if (fabsf(y1 - y0) < 1e-4f) return;
        int8_t dir = 1;
        if (y1 < y0) {
            float tx = x0; x0 = x1; x1 = tx;
            float ty = y0; y0 = y1; y1 = ty;
            dir = -1;
        }
        int32_t sy0 = (int32_t)floorf(y0 * (float)SUB_Y + 0.5f);
        int32_t sy1 = (int32_t)floorf(y1 * (float)SUB_Y + 0.5f);
        if (sy0 == sy1) return;
        if (sy1 <= 0 || sy0 >= num_buckets) return;

        float dy = (y1 - y0) * (float)SUB_Y;
        float dx_dy = (x1 - x0) / dy;
        float x_start = x0 + ((float)sy0 + 0.5f - y0 * (float)SUB_Y) * dx_dy;

        if (sy0 < 0) {
            x_start += (float)(-sy0) * dx_dy;
            sy0 = 0;
        }
        if (sy1 > num_buckets) sy1 = num_buckets;
        if (sy0 >= sy1) return;

        if (count >= cap) {
            cap *= 2;
            edges = (Edge*)glorp_realloc(edges, (size_t)cap * sizeof(Edge));
        }
        int32_t idx = count++;
        edges[idx] = Edge{sy0, sy1, x_start, dx_dy, dir, buckets[sy0]};
        buckets[sy0] = idx;
    }

    void flatten_cubic(float x0, float y0, float x1, float y1,
                       float x2, float y2, float x3, float y3, int depth) {
        // Wang / midpoint flatness test
        float d1 = fabsf((x1 - x0) * (y3 - y0) - (y1 - y0) * (x3 - x0));
        float d2 = fabsf((x2 - x0) * (y3 - y0) - (y2 - y0) * (x3 - x0));
        float dx = x3 - x0, dy = y3 - y0;
        float len2 = dx * dx + dy * dy;
        if (depth >= 5 || ((d1 + d2) * (d1 + d2) <= 0.12f * len2)) {
            add_line(x0, y0, x3, y3);
            return;
        }
        float x01 = 0.5f * (x0 + x1), y01 = 0.5f * (y0 + y1);
        float x12 = 0.5f * (x1 + x2), y12 = 0.5f * (y1 + y2);
        float x23 = 0.5f * (x2 + x3), y23 = 0.5f * (y2 + y3);
        float x012 = 0.5f * (x01 + x12), y012 = 0.5f * (y01 + y12);
        float x123 = 0.5f * (x12 + x23), y123 = 0.5f * (y12 + y23);
        float x0123 = 0.5f * (x012 + x123), y0123 = 0.5f * (y012 + y123);
        flatten_cubic(x0, y0, x01, y01, x012, y012, x0123, y0123, depth + 1);
        flatten_cubic(x0123, y0123, x123, y123, x23, y23, x3, y3, depth + 1);
    }
};

struct ActiveEdge {
    int32_t y_bot;
    float x;
    float dx_dy;
    int8_t dir;
};

static void build_edge_table(const Path& path, EdgeTable* et) {
    float cur_x = 0.0f, cur_y = 0.0f;
    float start_x = 0.0f, start_y = 0.0f;
    bool open = false;

    for (int32_t i = 0; i < path.count; i++) {
        const PathSeg& s = path.segs[i];
        switch (s.cmd) {
            case PathCmd::Move:
                if (open) et->add_line(cur_x, cur_y, start_x, start_y);
                cur_x = start_x = s.x1;
                cur_y = start_y = s.y1;
                open = true;
                break;
            case PathCmd::Line:
                et->add_line(cur_x, cur_y, s.x1, s.y1);
                cur_x = s.x1; cur_y = s.y1;
                break;
            case PathCmd::Cubic:
                et->flatten_cubic(cur_x, cur_y, s.x1, s.y1, s.x2, s.y2, s.x3, s.y3, 0);
                cur_x = s.x3; cur_y = s.y3;
                break;
            case PathCmd::Close:
                if (open) {
                    et->add_line(cur_x, cur_y, start_x, start_y);
                    cur_x = start_x; cur_y = start_y;
                    open = false;
                }
                break;
        }
    }
    if (open) et->add_line(cur_x, cur_y, start_x, start_y);
}

void rasterize_path_to_rle(const Path& path, int32_t width, int32_t height, RleImage* out) {
    out->clear();
    EdgeTable et;
    et.init(height);
    build_edge_table(path, &et);

    ActiveEdge* aet = (ActiveEdge*)glorp_malloc(256 * sizeof(ActiveEdge));
    int32_t aet_cap = 256;
    int32_t aet_count = 0;

    // 8x sub-scanline row accumulator (8-bit coverage per pixel across SUB_Y=8 subrows)
    uint16_t* row_cov = (uint16_t*)glorp_malloc((size_t)(width + 4) * sizeof(uint16_t));
    // Sub-pixel horizontal coverage in 1/8ths using saturating-float-to-int
    for (int32_t y = 0; y < height; y++) {
        memset(row_cov, 0, (size_t)width * sizeof(uint16_t));
        bool row_has_any = false;

        for (int32_t sub = 0; sub < SUB_Y; sub++) {
            int32_t sy = y * SUB_Y + sub;
            // Retire finished edges
            int32_t w_idx = 0;
            for (int32_t i = 0; i < aet_count; i++) {
                if (aet[i].y_bot > sy) {
                    aet[w_idx++] = aet[i];
                }
            }
            aet_count = w_idx;

            // Insert bucket edges
            for (int32_t e = et.buckets[sy]; e != -1; e = et.edges[e].next) {
                if (aet_count >= aet_cap) {
                    aet_cap *= 2;
                    aet = (ActiveEdge*)glorp_realloc(aet, (size_t)aet_cap * sizeof(ActiveEdge));
                }
                aet[aet_count++] = ActiveEdge{et.edges[e].y_bot, et.edges[e].x, et.edges[e].dx_dy, et.edges[e].dir};
            }

            if (aet_count == 0) continue;
            row_has_any = true;

            // Insertion sort AET by x
            for (int32_t i = 1; i < aet_count; i++) {
                ActiveEdge key = aet[i];
                int32_t j = i - 1;
                while (j >= 0 && aet[j].x > key.x) {
                    aet[j + 1] = aet[j];
                    j--;
                }
                aet[j + 1] = key;
            }

            // Non-zero winding rule fill across active edge intervals with fractional pixel coverage
            int32_t winding = 0;
            float span_start = 0.0f;
            for (int32_t i = 0; i < aet_count; i++) {
                int32_t prev_w = winding;
                winding += aet[i].dir;
                if (prev_w == 0 && winding != 0) {
                    span_start = aet[i].x;
                } else if (prev_w != 0 && winding == 0) {
                    float fx0 = span_start;
                    float fx1 = aet[i].x;
                    if (fx1 > fx0 && fx1 > 0.0f && fx0 < (float)width) {
                        if (fx0 < 0.0f) fx0 = 0.0f;
                        if (fx1 > (float)width) fx1 = (float)width;
                        int32_t ix0 = (int32_t)floorf(fx0);
                        int32_t ix1 = (int32_t)floorf(fx1);
                        if (ix0 == ix1) {
                            if (ix0 < width) {
                                int32_t c = wasm_i32x4_extract_lane(
                                    wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_splat((fx1 - fx0) * 32.0f + 0.5f)), 0);
                                row_cov[ix0] += (uint16_t)c;
                            }
                        } else {
                            if (ix0 < width) {
                                float frac0 = (float)(ix0 + 1) - fx0;
                                int32_t c0 = wasm_i32x4_extract_lane(
                                    wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_splat(frac0 * 32.0f + 0.5f)), 0);
                                row_cov[ix0] += (uint16_t)c0;
                            }
                            for (int32_t px = ix0 + 1; px < ix1 && px < width; px++) {
                                row_cov[px] += 32;
                            }
                            if (ix1 < width) {
                                float frac1 = fx1 - (float)ix1;
                                int32_t c1 = wasm_i32x4_extract_lane(
                                    wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_splat(frac1 * 32.0f + 0.5f)), 0);
                                row_cov[ix1] += (uint16_t)c1;
                            }
                        }
                    }
                }
                aet[i].x += aet[i].dx_dy;
            }
        }

        if (!row_has_any) continue;

        // Encode row coverage into RLE spans (SUB_Y=8 * 32 = 256 max; clamp to 255)
        int32_t x = 0;
        while (x < width) {
            uint16_t v = row_cov[x];
            if (v == 0) { x++; continue; }
            uint8_t cov = v >= 255 ? 255 : (uint8_t)v;
            int32_t x1 = x + 1;
            while (x1 < width) {
                uint16_t nv = row_cov[x1];
                uint8_t ncov = nv >= 255 ? 255 : (uint8_t)nv;
                if (ncov != cov) break;
                x1++;
            }
            out->push_span(y, (int16_t)x, (int16_t)x1, cov);
            x = x1;
        }
    }
}

void rasterize_stroked_to_rle(const Path& path, float border_w, int32_t width, int32_t height, RleImage* out) {
    out->clear();
    if (border_w <= 0.1f) return;

    // First rasterize interior fill, then dilate coverage RLE with a circular kernel of radius border_w
    RleImage base;
    base.init(width, height);
    rasterize_path_to_rle(path, width, height, &base);

    int32_t rad = (int32_t)ceilf(border_w);
    if (rad > 8) rad = 8;

    uint8_t* row_out = (uint8_t*)glorp_malloc((size_t)width);
    for (int32_t y = 0; y < height; y++) {
        memset(row_out, 0, (size_t)width);
        bool any = false;
        int32_t dy0 = y - rad; if (dy0 < 0) dy0 = 0;
        int32_t dy1 = y + rad; if (dy1 >= height) dy1 = height - 1;

        for (int32_t sy = dy0; sy <= dy1; sy++) {
            const RleRow& rr = base.rows[sy];
            if (rr.count == 0) continue;
            float dyf = (float)(sy - y);
            float max_dx_f = border_w * border_w - dyf * dyf;
            if (max_dx_f < 0.0f) continue;
            int32_t dx_rad = (int32_t)floorf(sqrtf(max_dx_f) + 0.5f);
            any = true;
            for (int32_t i = 0; i < rr.count; i++) {
                const RleSpan& sp = base.spans[rr.offset + i];
                int32_t sx0 = sp.x0 - dx_rad; if (sx0 < 0) sx0 = 0;
                int32_t sx1 = sp.x1 + dx_rad; if (sx1 > width) sx1 = width;
                // SIMD128 max-dilation over span
                v128_t cvec = wasm_i8x16_splat((int8_t)sp.cov);
                int32_t x = sx0;
                for (; x + 16 <= sx1; x += 16) {
                    v128_t cur = wasm_v128_load(row_out + x);
                    wasm_v128_store(row_out + x, wasm_u8x16_max(cur, cvec));
                }
                for (; x < sx1; x++) {
                    if (sp.cov > row_out[x]) row_out[x] = sp.cov;
                }
            }
        }
        if (!any) continue;
        int32_t x = 0;
        while (x < width) {
            uint8_t cov = row_out[x];
            if (cov == 0) { x++; continue; }
            int32_t x1 = x + 1;
            while (x1 < width && row_out[x1] == cov) x1++;
            out->push_span(y, (int16_t)x, (int16_t)x1, cov);
            x = x1;
        }
    }
}

void blur_offset_rle(const RleImage& src, int32_t dx, int32_t dy, int32_t blur_radius, RleImage* out) {
    out->clear();
    int32_t w = src.width;
    int32_t h = src.height;
    if (blur_radius <= 0) {
        for (int32_t y = 0; y < h; y++) {
            int32_t ny = y + dy;
            if (ny < 0 || ny >= h) continue;
            const RleRow& rr = src.rows[y];
            for (int32_t i = 0; i < rr.count; i++) {
                const RleSpan& sp = src.spans[rr.offset + i];
                out->push_span(ny, (int16_t)(sp.x0 + dx), (int16_t)(sp.x1 + dx), sp.cov);
            }
        }
        return;
    }

    int32_t r = blur_radius > 4 ? 4 : blur_radius;
    int32_t diam = 2 * r + 1;
    uint16_t* row_sum = (uint16_t*)glorp_malloc((size_t)w * sizeof(uint16_t));
    uint8_t* tmp_cov = (uint8_t*)glorp_malloc((size_t)w);

    for (int32_t y = 0; y < h; y++) {
        memset(row_sum, 0, (size_t)w * sizeof(uint16_t));
        bool any = false;
        for (int32_t ky = -r; ky <= r; ky++) {
            int32_t sy = y - dy + ky;
            if (sy < 0 || sy >= h) continue;
            const RleRow& rr = src.rows[sy];
            if (rr.count == 0) continue;
            any = true;
            for (int32_t i = 0; i < rr.count; i++) {
                const RleSpan& sp = src.spans[rr.offset + i];
                int32_t sx0 = sp.x0 + dx;
                int32_t sx1 = sp.x1 + dx;
                if (sx0 < 0) sx0 = 0;
                if (sx1 > w) sx1 = w;
                for (int32_t x = sx0; x < sx1; x++) row_sum[x] += sp.cov;
            }
        }
        if (!any) continue;
        // Horizontal box pass
        int32_t norm = diam * diam;
        for (int32_t x = 0; x < w; x++) {
            int32_t acc = 0;
            int32_t x0 = x - r; if (x0 < 0) x0 = 0;
            int32_t x1 = x + r; if (x1 >= w) x1 = w - 1;
            for (int32_t kx = x0; kx <= x1; kx++) acc += row_sum[kx];
            int32_t v = (acc + norm / 2) / norm;
            tmp_cov[x] = v > 255 ? 255 : (uint8_t)v;
        }
        int32_t x = 0;
        while (x < w) {
            uint8_t cov = tmp_cov[x];
            if (cov == 0) { x++; continue; }
            int32_t x1 = x + 1;
            while (x1 < w && tmp_cov[x1] == cov) x1++;
            out->push_span(y, (int16_t)x, (int16_t)x1, cov);
            x = x1;
        }
    }
}

void apply_clip_mask_rle(const RleImage& src, const RleImage& mask, bool inverse, RleImage* out) {
    out->clear();
    int32_t w = src.width;
    uint8_t* mrow = (uint8_t*)glorp_malloc((size_t)w);

    for (int32_t y = 0; y < src.height; y++) {
        const RleRow& sr = src.rows[y];
        if (sr.count == 0) continue;
        const RleRow& mr = mask.rows[y];

        if (!inverse && mr.count == 0) continue;
        if (inverse && mr.count == 0) {
            for (int32_t i = 0; i < sr.count; i++) {
                const RleSpan& sp = src.spans[sr.offset + i];
                out->push_span(y, sp.x0, sp.x1, sp.cov);
            }
            continue;
        }

        memset(mrow, inverse ? 255 : 0, (size_t)w);
        for (int32_t i = 0; i < mr.count; i++) {
            const RleSpan& msp = mask.spans[mr.offset + i];
            uint8_t mv = inverse ? (uint8_t)(255 - msp.cov) : msp.cov;
            memset(mrow + msp.x0, mv, (size_t)(msp.x1 - msp.x0));
        }

        for (int32_t i = 0; i < sr.count; i++) {
            const RleSpan& sp = src.spans[sr.offset + i];
            int32_t x = sp.x0;
            while (x < sp.x1) {
                uint8_t c = (uint8_t)(((uint32_t)sp.cov * (uint32_t)mrow[x] + 127u) / 255u);
                int32_t x1 = x + 1;
                while (x1 < sp.x1) {
                    uint8_t nc = (uint8_t)(((uint32_t)sp.cov * (uint32_t)mrow[x1] + 127u) / 255u);
                    if (nc != c) break;
                    x1++;
                }
                if (c > 0) out->push_span(y, (int16_t)x, (int16_t)x1, c);
                x = x1;
            }
        }
    }
}

} // namespace ass
