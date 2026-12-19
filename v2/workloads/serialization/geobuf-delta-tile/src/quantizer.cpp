#include "quantizer.hpp"
#include <wasm_simd128.h>

namespace mvt {

void quantize_points_simd(const Point2f* src, Point2i* dst, size_t count, int32_t extent) {
    const float scale = static_cast<float>(extent);
    const v128_t v_scale = wasm_f32x4_splat(scale);
    const v128_t v_half = wasm_f32x4_splat(0.5f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_max = wasm_f32x4_splat(scale);

    size_t i = 0;
    // Process 2 Point2f (4 floats) per SIMD iteration.
    for (; i + 1 < count; i += 2) {
        v128_t v = wasm_v128_load(&src[i]);
        v = wasm_f32x4_mul(v, v_scale);
        v = wasm_f32x4_add(v, v_half);
        v = wasm_f32x4_max(v, v_zero);
        v = wasm_f32x4_min(v, v_max);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(v);
        wasm_v128_store(&dst[i], qi);
    }

    if (i < count) {
        float fx = src[i].x * scale + 0.5f;
        float fy = src[i].y * scale + 0.5f;
        if (fx < 0.0f) fx = 0.0f;
        if (fx > scale) fx = scale;
        if (fy < 0.0f) fy = 0.0f;
        if (fy > scale) fy = scale;
        dst[i].x = __builtin_wasm_trunc_saturate_s_i32_f32(fx);
        dst[i].y = __builtin_wasm_trunc_saturate_s_i32_f32(fy);
    }
}

int64_t ring_signed_area2(const Point2i* pts, size_t count) {
    if (count < 3) return 0;
    int64_t area2 = 0;
    for (size_t i = 0; i < count; i++) {
        size_t j = (i + 1 < count) ? (i + 1) : 0;
        area2 += static_cast<int64_t>(pts[i].x) * static_cast<int64_t>(pts[j].y) -
                 static_cast<int64_t>(pts[j].x) * static_cast<int64_t>(pts[i].y);
    }
    return area2;
}

void enforce_ring_winding(Point2i* pts, size_t count, bool cw_screen) {
    if (count < 3) return;
    int64_t area2 = ring_signed_area2(pts, count);
    // In MVT screen coordinates (origin top-left, Y down), CW has positive shoelace area2.
    bool is_cw = (area2 > 0);
    if (is_cw != cw_screen) {
        for (size_t lo = 0, hi = count - 1; lo < hi; lo++, hi--) {
            Point2i tmp = pts[lo];
            pts[lo] = pts[hi];
            pts[hi] = tmp;
        }
    }
}

size_t encode_point_commands(const Point2i* pts, size_t count, uint32_t* out_cmds, size_t cap) {
    if (count == 0 || cap < 1 + count * 2) return 0;
    size_t pos = 0;
    out_cmds[pos++] = make_command(CMD_MOVE_TO, static_cast<uint32_t>(count));
    int32_t cx = 0;
    int32_t cy = 0;
    for (size_t i = 0; i < count; i++) {
        int32_t dx = pts[i].x - cx;
        int32_t dy = pts[i].y - cy;
        out_cmds[pos++] = zigzag32(dx);
        out_cmds[pos++] = zigzag32(dy);
        cx = pts[i].x;
        cy = pts[i].y;
    }
    return pos;
}

size_t encode_linestring_commands(const Point2i* pts, size_t count, uint32_t* out_cmds, size_t cap) {
    if (count < 2 || cap < 4) return 0;
    size_t pos = 0;
    out_cmds[pos++] = make_command(CMD_MOVE_TO, 1);
    out_cmds[pos++] = zigzag32(pts[0].x);
    out_cmds[pos++] = zigzag32(pts[0].y);
    int32_t cx = pts[0].x;
    int32_t cy = pts[0].y;

    size_t cmd_idx = pos++;
    uint32_t line_count = 0;
    for (size_t i = 1; i < count; i++) {
        int32_t dx = pts[i].x - cx;
        int32_t dy = pts[i].y - cy;
        if (dx == 0 && dy == 0) continue;
        if (pos + 2 > cap) break;
        out_cmds[pos++] = zigzag32(dx);
        out_cmds[pos++] = zigzag32(dy);
        cx = pts[i].x;
        cy = pts[i].y;
        line_count++;
    }
    if (line_count == 0) return 0;
    out_cmds[cmd_idx] = make_command(CMD_LINE_TO, line_count);
    return pos;
}

size_t encode_polygon_commands(
    const Point2i* const* rings,
    const size_t* ring_counts,
    size_t num_rings,
    uint32_t* out_cmds,
    size_t cap
) {
    size_t pos = 0;
    int32_t cx = 0;
    int32_t cy = 0;

    for (size_t r = 0; r < num_rings; r++) {
        const Point2i* pts = rings[r];
        size_t n = ring_counts[r];
        if (n < 3) continue;
        // Drop explicit closing vertex if equal to start vertex (MVT uses ClosePath).
        if (pts[n - 1].x == pts[0].x && pts[n - 1].y == pts[0].y) {
            n--;
        }
        if (n < 3) continue;
        if (pos + 5 + n * 2 > cap) break;

        out_cmds[pos++] = make_command(CMD_MOVE_TO, 1);
        out_cmds[pos++] = zigzag32(pts[0].x - cx);
        out_cmds[pos++] = zigzag32(pts[0].y - cy);
        cx = pts[0].x;
        cy = pts[0].y;

        size_t line_cmd_idx = pos++;
        uint32_t line_count = 0;
        for (size_t i = 1; i < n; i++) {
            int32_t dx = pts[i].x - cx;
            int32_t dy = pts[i].y - cy;
            if (dx == 0 && dy == 0) continue;
            out_cmds[pos++] = zigzag32(dx);
            out_cmds[pos++] = zigzag32(dy);
            cx = pts[i].x;
            cy = pts[i].y;
            line_count++;
        }
        if (line_count < 2) {
            // Roll back degenerate ring.
            pos = line_cmd_idx - 3;
            continue;
        }
        out_cmds[line_cmd_idx] = make_command(CMD_LINE_TO, line_count);
        out_cmds[pos++] = make_command(CMD_CLOSE_PATH, 1);
    }
    return pos;
}

} // namespace mvt
