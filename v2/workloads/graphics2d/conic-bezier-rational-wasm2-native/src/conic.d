module conic;

extern(C) @nogc nothrow:

struct Vec2 {
    double x;
    double y;
}

struct Vec3H {
    double x;
    double y;
    double w;
}

enum ConicKind : ubyte {
    ELLIPSE = 0,
    PARABOLA = 1,
    HYPERBOLA = 2,
}

struct Conic {
    Vec2 p0;
    Vec2 p1;
    Vec2 p2;
    double w; // weight of p1 (p0 and p2 have weight 1.0)
}

double fabs_d(double v) {
    return v < 0.0 ? -v : v;
}

double fsqrt_nr(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 12; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

ConicKind classify_conic(const ref Conic c) {
    double d = c.w - 1.0;
    if (fabs_d(d) < 1e-11) return ConicKind.PARABOLA;
    return c.w < 1.0 ? ConicKind.ELLIPSE : ConicKind.HYPERBOLA;
}

Vec2 eval_conic(const ref Conic c, double t) {
    double s = 1.0 - t;
    double b0 = s * s;
    double b1 = 2.0 * s * t * c.w;
    double b2 = t * t;
    double denom = b0 + b1 + b2;
    double inv = 1.0 / denom;
    return Vec2(
        (b0 * c.p0.x + b1 * c.p1.x + b2 * c.p2.x) * inv,
        (b0 * c.p0.y + b1 * c.p1.y + b2 * c.p2.y) * inv
    );
}

Vec2 eval_conic_deriv(const ref Conic c, double t) {
    double s = 1.0 - t;
    // Homogeneous curve H(t) = (X(t), Y(t), W(t))
    double w0 = 1.0;
    double w1 = c.w;
    double w2 = 1.0;

    double hx = s * s * c.p0.x + 2.0 * s * t * w1 * c.p1.x + t * t * c.p2.x;
    double hy = s * s * c.p0.y + 2.0 * s * t * w1 * c.p1.y + t * t * c.p2.y;
    double hw = s * s * w0 + 2.0 * s * t * w1 + t * t * w2;

    double dhx = 2.0 * s * (w1 * c.p1.x - c.p0.x) + 2.0 * t * (c.p2.x - w1 * c.p1.x);
    double dhy = 2.0 * s * (w1 * c.p1.y - c.p0.y) + 2.0 * t * (c.p2.y - w1 * c.p1.y);
    double dhw = 2.0 * s * (w1 - w0) + 2.0 * t * (w2 - w1);

    double inv_w2 = 1.0 / (hw * hw);
    return Vec2(
        (dhx * hw - hx * dhw) * inv_w2,
        (dhy * hw - hy * dhw) * inv_w2
    );
}

// Exact homogeneous de Casteljau split at t in (0, 1) with Möbius reparameterization
// so both child conics preserve w0 = w2 = 1.0.
void split_conic_at(const ref Conic c, double t, out Conic left, out Conic right) {
    double s = 1.0 - t;
    Vec3H q0 = Vec3H(c.p0.x, c.p0.y, 1.0);
    Vec3H q1 = Vec3H(c.p1.x * c.w, c.p1.y * c.w, c.w);
    Vec3H q2 = Vec3H(c.p2.x, c.p2.y, 1.0);

    Vec3H r0 = Vec3H(s * q0.x + t * q1.x, s * q0.y + t * q1.y, s * q0.w + t * q1.w);
    Vec3H r1 = Vec3H(s * q1.x + t * q2.x, s * q1.y + t * q2.y, s * q1.w + t * q2.w);
    Vec3H m  = Vec3H(s * r0.x + t * r1.x, s * r0.y + t * r1.y, s * r0.w + t * r1.w);

    Vec2 pm = Vec2(m.x / m.w, m.y / m.w);
    Vec2 pr0 = Vec2(r0.x / r0.w, r0.y / r0.w);
    Vec2 pr1 = Vec2(r1.x / r1.w, r1.y / r1.w);

    // Renormalize weights: w_norm = w1 / sqrt(w0 * w2)
    double wl = r0.w / fsqrt_nr(q0.w * m.w);
    double wr = r1.w / fsqrt_nr(m.w * q2.w);

    left = Conic(c.p0, pr0, pm, wl);
    right = Conic(pm, pr1, c.p2, wr);
}

// Fast exact midpoint split at t = 0.5: w' = sqrt((1 + w) / 2)
void split_conic_half(const ref Conic c, out Conic left, out Conic right) {
    double inv = 1.0 / (1.0 + c.w);
    Vec2 r0 = Vec2((c.p0.x + c.w * c.p1.x) * inv, (c.p0.y + c.w * c.p1.y) * inv);
    Vec2 r1 = Vec2((c.w * c.p1.x + c.p2.x) * inv, (c.w * c.p1.y + c.p2.y) * inv);
    double inv_mid = 1.0 / (2.0 * (1.0 + c.w));
    Vec2 pm = Vec2(
        (c.p0.x + 2.0 * c.w * c.p1.x + c.p2.x) * inv_mid,
        (c.p0.y + 2.0 * c.w * c.p1.y + c.p2.y) * inv_mid
    );
    double wn = fsqrt_nr(0.5 * (1.0 + c.w));
    left = Conic(c.p0, r0, pm, wn);
    right = Conic(pm, r1, c.p2, wn);
}

// Conic midpoint deviation from chord p0-p2
double conic_flatness_err_sq(const ref Conic c) {
    Vec2 mid = eval_conic(c, 0.5);
    double cx = 0.5 * (c.p0.x + c.p2.x);
    double cy = 0.5 * (c.p0.y + c.p2.y);
    double dx = mid.x - cx;
    double dy = mid.y - cy;
    return dx * dx + dy * dy;
}

enum uint MAX_FLAT_PTS = 512;

struct ConicStackItem {
    Conic c;
    uint depth;
}

uint flatten_conic(const ref Conic root, double tol, Vec2* out_pts, uint max_pts) {
    ConicStackItem[64] stack;
    uint top = 0;
    uint count = 0;
    double tol_sq = tol * tol;

    if (count < max_pts) {
        out_pts[count++] = root.p0;
    }
    stack[top++] = ConicStackItem(root, 0);

    while (top > 0) {
        ConicStackItem item = stack[--top];
        double err_sq = conic_flatness_err_sq(item.c);
        if (err_sq <= tol_sq || item.depth >= 9 || top + 2 >= 64) {
            if (count < max_pts) {
                out_pts[count++] = item.c.p2;
            }
        } else {
            Conic l, r;
            split_conic_half(item.c, l, r);
            stack[top++] = ConicStackItem(r, item.depth + 1);
            stack[top++] = ConicStackItem(l, item.depth + 1);
        }
    }
    return count;
}
