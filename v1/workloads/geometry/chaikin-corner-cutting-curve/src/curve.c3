module curve;

const usz MAX_PTS = 4096;

struct Vec2 {
    double x;
    double y;
}

struct CurveStats {
    double length;
    double signed_area;
    double min_x;
    double max_x;
    double min_y;
    double max_y;
}

struct ChaikinBuffer {
    Vec2[MAX_PTS] buf_a;
    Vec2[MAX_PTS] buf_b;
    usz count;
    bool use_b;
    bool closed;
}

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    // Scale initial estimate into [0.5, 2.0] range for guaranteed rapid convergence
    double scale = 1.0;
    double v = x;
    while (v >= 4.0) {
        v *= 0.25;
        scale *= 2.0;
    }
    while (v < 0.25) {
        v *= 4.0;
        scale *= 0.5;
    }
    g = 0.5 * (v + 1.0);
    for (int i = 0; i < 8; i++) {
        g = 0.5 * (g + v / g);
    }
    return g * scale;
}

fn Vec2 lerp2(Vec2 a, Vec2 b, double t) @inline {
    return {
        .x = a.x + (b.x - a.x) * t,
        .y = a.y + (b.y - a.y) * t,
    };
}

fn Vec2* active_ptr(ChaikinBuffer* cb) @inline {
    return cb.use_b ? &cb.buf_b[0] : &cb.buf_a[0];
}

fn Vec2* back_ptr(ChaikinBuffer* cb) @inline {
    return cb.use_b ? &cb.buf_a[0] : &cb.buf_b[0];
}

fn void curve_init(ChaikinBuffer* cb, Vec2* pts, usz n, bool closed) {
    if (n > MAX_PTS) n = MAX_PTS;
    cb.count = n;
    cb.use_b = false;
    cb.closed = closed;
    for (usz i = 0; i < n; i++) {
        cb.buf_a[i] = pts[i];
    }
}

fn bool curve_subdivide(ChaikinBuffer* cb, double ratio) {
    usz n = cb.count;
    if (n < 2) return false;

    Vec2* src = active_ptr(cb);
    Vec2* dst = back_ptr(cb);
    usz out_n = 0;

    if (cb.closed) {
        if (n * 2 > MAX_PTS) return false;
        for (usz i = 0; i < n; i++) {
            Vec2 p0 = src[i];
            Vec2 p1 = src[(i + 1) % n];
            dst[out_n++] = lerp2(p0, p1, ratio);
            dst[out_n++] = lerp2(p0, p1, 1.0 - ratio);
        }
    } else {
        if (n < 3) return false;
        usz needed = 2 * (n - 1);
        if (needed > MAX_PTS) return false;

        // Endpoint-preserving Chaikin subdivision
        dst[out_n++] = src[0];
        dst[out_n++] = lerp2(src[0], src[1], 1.0 - ratio);
        for (usz i = 1; i + 2 < n; i++) {
            dst[out_n++] = lerp2(src[i], src[i + 1], ratio);
            dst[out_n++] = lerp2(src[i], src[i + 1], 1.0 - ratio);
        }
        dst[out_n++] = lerp2(src[n - 2], src[n - 1], ratio);
        dst[out_n++] = src[n - 1];
    }

    cb.count = out_n;
    cb.use_b = !cb.use_b;
    return true;
}

fn CurveStats curve_measure(ChaikinBuffer* cb) {
    CurveStats st = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
    usz n = cb.count;
    if (n == 0) return st;

    Vec2* pts = active_ptr(cb);
    st.min_x = pts[0].x;
    st.max_x = pts[0].x;
    st.min_y = pts[0].y;
    st.max_y = pts[0].y;

    usz segs = cb.closed ? n : (n - 1);
    double perim = 0.0;
    double area2 = 0.0;

    for (usz i = 0; i < n; i++) {
        Vec2 p = pts[i];
        if (p.x < st.min_x) st.min_x = p.x;
        if (p.x > st.max_x) st.max_x = p.x;
        if (p.y < st.min_y) st.min_y = p.y;
        if (p.y > st.max_y) st.max_y = p.y;
    }

    for (usz i = 0; i < segs; i++) {
        Vec2 a = pts[i];
        Vec2 b = pts[(i + 1) % n];
        double dx = b.x - a.x;
        double dy = b.y - a.y;
        perim += sqrt_f64(dx * dx + dy * dy);
        if (cb.closed) {
            area2 += (a.x * b.y - b.x * a.y);
        }
    }

    st.length = perim;
    st.signed_area = 0.5 * area2;
    return st;
}
