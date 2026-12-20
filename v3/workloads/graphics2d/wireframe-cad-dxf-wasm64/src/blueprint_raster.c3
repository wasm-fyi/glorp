module blueprint_raster;

import cad_math;
import dxf_parser;

const int BP_W = 192;
const int BP_H = 128;

struct BlueprintCanvas {
    char[BP_W * BP_H] pixels;
    uint drawn_pixels;
}

fn void clear_canvas(BlueprintCanvas* c, char bg) {
    for (int i = 0; i < BP_W * BP_H; i++) {
        c.pixels[i] = bg;
    }
    c.drawn_pixels = 0;
}

fn void plot_px(BlueprintCanvas* c, int x, int y, char val) {
    if (x < 0 || x >= BP_W || y < 0 || y >= BP_H) return;
    int idx = y * BP_W + x;
    if (c.pixels[idx] == 0) c.drawn_pixels++;
    c.pixels[idx] = val;
}

fn void draw_line_bresenham(BlueprintCanvas* c, int x0, int y0, int x1, int y1, char color, bool dashed) {
    int dx = x1 - x0;
    int sx = dx >= 0 ? 1 : -1;
    if (dx < 0) dx = -dx;

    int dy = y1 - y0;
    int sy = dy >= 0 ? 1 : -1;
    if (dy < 0) dy = -dy;

    int err = dx - dy;
    int step = 0;

    while (true) {
        if (!dashed || ((step >> 2) & 1) == 0) {
            plot_px(c, x0, y0, color);
        }
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 > -dy) {
            err -= dy;
            x0 += sx;
        }
        if (e2 < dx) {
            err += dx;
            y0 += sy;
        }
        step++;
        if (step > 1024) break;
    }
}

fn void rasterize_document(dxf_parser::DxfDocument* doc, BlueprintCanvas* canvas) {
    clear_canvas(canvas, 0);
    if (!doc.has_extents || doc.prim_count == 0) return;

    double w = doc.ext_max_x - doc.ext_min_x;
    double h = doc.ext_max_y - doc.ext_min_y;
    if (w < 1e-6) w = 1.0;
    if (h < 1e-6) h = 1.0;

    double margin = 8.0;
    double sx = ((double)BP_W - 2.0 * margin) / w;
    double sy = ((double)BP_H - 2.0 * margin) / h;
    double scale = sx < sy ? sx : sy;

    double ox = margin + 0.5 * ((double)BP_W - 2.0 * margin - w * scale) - doc.ext_min_x * scale;
    double oy = margin + 0.5 * ((double)BP_H - 2.0 * margin - h * scale) - doc.ext_min_y * scale;

    for (uint i = 0; i < doc.prim_count; i++) {
        dxf_parser::RenderPrim p = doc.prims[i];
        char col = (char)((p.color_aci & 15) + 1);

        if (p.kind == dxf_parser::PrimKind.PRIM_LINE) {
            int x0 = cad_math::dround_i32(p.x0 * scale + ox);
            int y0 = (BP_H - 1) - cad_math::dround_i32(p.y0 * scale + oy);
            int x1 = cad_math::dround_i32(p.x1 * scale + ox);
            int y1 = (BP_H - 1) - cad_math::dround_i32(p.y1 * scale + oy);
            draw_line_bresenham(canvas, x0, y0, x1, y1, col, p.dashed);
        } else {
            // Arc or Circle tessellation
            double sweep = p.a1 - p.a0;
            double r_px = p.radius * scale;
            int segs = (int)(cad_math::dabs(sweep) * (r_px * 0.25 + 6.0));
            if (segs < 8) segs = 8;
            if (segs > 64) segs = 64;

            double da = sweep / (double)segs;
            double px = p.x0 + p.radius * cad_math::dcos(p.a0);
            double py = p.y0 + p.radius * cad_math::dsin(p.a0);
            int ix0 = cad_math::dround_i32(px * scale + ox);
            int iy0 = (BP_H - 1) - cad_math::dround_i32(py * scale + oy);

            for (int s = 1; s <= segs; s++) {
                double ang = p.a0 + da * (double)s;
                double nx = p.x0 + p.radius * cad_math::dcos(ang);
                double ny = p.y0 + p.radius * cad_math::dsin(ang);
                int ix1 = cad_math::dround_i32(nx * scale + ox);
                int iy1 = (BP_H - 1) - cad_math::dround_i32(ny * scale + oy);
                draw_line_bresenham(canvas, ix0, iy0, ix1, iy1, col, p.dashed);
                ix0 = ix1;
                iy0 = iy1;
            }
        }
    }
}
