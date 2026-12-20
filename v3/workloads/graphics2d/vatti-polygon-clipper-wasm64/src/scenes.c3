module scenes;

import geom;

// Generate an N-pointed star polygon (CCW) centered at (cx, cy)
fn int make_star(geom::Point64* out, int points, double cx, double cy, double r_outer, double r_inner, double phase) {
    int total = points * 2;
    for (int i = 0; i < total; i++) {
        double ang = phase + (double)i * geom::TWO_PI / (double)total;
        double r = ((i & 1) == 0) ? r_outer : r_inner;
        out[i].x = geom::round_i64((cx + r * geom::cos_f64(ang)) * (double)geom::SCALE);
        out[i].y = geom::round_i64((cy + r * geom::sin_f64(ang)) * (double)geom::SCALE);
    }
    return total;
}

// Generate an involute-style gear polygon (CCW, 4 vertices per tooth)
fn int make_gear(geom::Point64* out, int teeth, double cx, double cy, double r_root, double r_tip, double phase) {
    int n = 0;
    double step = geom::TWO_PI / (double)teeth;
    for (int t = 0; t < teeth; t++) {
        double a0 = phase + (double)t * step;
        double a1 = a0 + step * 0.22;
        double a2 = a0 + step * 0.34;
        double a3 = a0 + step * 0.66;
        double a4 = a0 + step * 0.78;
        double[4] angs = { a1, a2, a3, a4 };
        double[4] rads = { r_root, r_tip, r_tip, r_root };
        for (int k = 0; k < 4; k++) {
            out[n].x = geom::round_i64((cx + rads[k] * geom::cos_f64(angs[k])) * (double)geom::SCALE);
            out[n].y = geom::round_i64((cy + rads[k] * geom::sin_f64(angs[k])) * (double)geom::SCALE);
            n++;
        }
    }
    return n;
}

// Generate regular polygon (CCW if cw == false, CW hole if cw == true)
fn int make_ngon(geom::Point64* out, int sides, double cx, double cy, double r, double phase, bool cw) {
    for (int i = 0; i < sides; i++) {
        int idx = cw ? (sides - 1 - i) : i;
        double ang = phase + (double)idx * geom::TWO_PI / (double)sides;
        out[i].x = geom::round_i64((cx + r * geom::cos_f64(ang)) * (double)geom::SCALE);
        out[i].y = geom::round_i64((cy + r * geom::sin_f64(ang)) * (double)geom::SCALE);
    }
    return sides;
}

// Generate axis-aligned rectangle (CCW if !cw, CW if cw)
fn int make_rect(geom::Point64* out, double x0, double y0, double x1, double y1, bool cw) {
    long lx0 = geom::round_i64(x0 * (double)geom::SCALE);
    long ly0 = geom::round_i64(y0 * (double)geom::SCALE);
    long lx1 = geom::round_i64(x1 * (double)geom::SCALE);
    long ly1 = geom::round_i64(y1 * (double)geom::SCALE);
    if (!cw) {
        out[0] = { lx0, ly0 };
        out[1] = { lx1, ly0 };
        out[2] = { lx1, ly1 };
        out[3] = { lx0, ly1 };
    } else {
        out[0] = { lx0, ly0 };
        out[1] = { lx0, ly1 };
        out[2] = { lx1, ly1 };
        out[3] = { lx1, ly0 };
    }
    return 4;
}

// Generate a self-intersecting Lissajous/spirograph curve (exercises NON_ZERO vs EVEN_ODD vs POSITIVE vs NEGATIVE!)
fn int make_lissajous(geom::Point64* out, int steps, double cx, double cy, double rx, double ry, int fx, int fy) {
    for (int i = 0; i < steps; i++) {
        double t = (double)i * geom::TWO_PI / (double)steps;
        double x = cx + rx * geom::sin_f64((double)fx * t + 0.35);
        double y = cy + ry * geom::sin_f64((double)fy * t);
        out[i].x = geom::round_i64(x * (double)geom::SCALE);
        out[i].y = geom::round_i64(y * (double)geom::SCALE);
    }
    return steps;
}

// Generate concave L-bracket / comb polygon for offsetting & VLSI mask stress
fn int make_comb(geom::Point64* out, double x0, double y0, double w, double h, int teeth) {
    int n = 0;
    long lx0 = geom::round_i64(x0 * (double)geom::SCALE);
    long ly0 = geom::round_i64(y0 * (double)geom::SCALE);
    long lx1 = geom::round_i64((x0 + w) * (double)geom::SCALE);
    out[n++] = { lx0, ly0 };
    out[n++] = { lx1, ly0 };
    double tw = w / (double)(teeth * 2 - 1);
    for (int t = teeth - 1; t >= 0; t--) {
        double rx = x0 + (double)(t * 2 + 1) * tw;
        double lx = x0 + (double)(t * 2) * tw;
        out[n++] = { geom::round_i64(rx * (double)geom::SCALE), geom::round_i64((y0 + h) * (double)geom::SCALE) };
        out[n++] = { geom::round_i64(lx * (double)geom::SCALE), geom::round_i64((y0 + h) * (double)geom::SCALE) };
        if (t > 0) {
            out[n++] = { geom::round_i64(lx * (double)geom::SCALE), geom::round_i64((y0 + h * 0.35) * (double)geom::SCALE) };
            out[n++] = { geom::round_i64((lx - tw) * (double)geom::SCALE), geom::round_i64((y0 + h * 0.35) * (double)geom::SCALE) };
        }
    }
    return n;
}
