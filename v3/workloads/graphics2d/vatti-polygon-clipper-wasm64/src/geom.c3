module geom;

alias Double2 = double[<2>];
alias Long2 = long[<2>];
alias Int4 = int[<4>];

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const long SCALE = 1024; // 10 fractional bits for fixed-point Vatti coordinates

struct Point64 {
    long x;
    long y;
}

struct Rect64 {
    long min_x;
    long min_y;
    long max_x;
    long max_y;
}

struct Vec2d {
    double x;
    double y;
}

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn long abs_i64(long x) @inline {
    return x < 0 ? -x : x;
}

// Saturating float-to-int64 rounding (exercises wasm2 nontrapping-fptoint)
fn long round_i64(double v) @inline {
    if (v >= 0.0) {
        return (long)(v + 0.5);
    }
    return (long)(v - 0.5);
}

// Pure Newton-Raphson sqrt (zero libm imports)
fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        double next = 0.5 * (g + x / g);
        if (abs_f64(next - g) <= 1e-15 * next) {
            g = next;
            break;
        }
        g = next;
    }
    return g;
}

// Range-reduced Taylor sin/cos (accurate to < 1e-13 across all angles, zero libm)
fn double wrap_pi(double x) {
    long k = (long)(x / TWO_PI);
    x -= (double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

fn double sin_f64(double x) {
    x = wrap_pi(x);
    if (x > HALF_PI) x = PI - x;
    if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 8; k++) {
        term = -term * x2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double cos_f64(double x) {
    return sin_f64(x + HALF_PI);
}

fn double atan_f64(double z) {
    bool neg = z < 0.0;
    if (neg) z = -z;
    bool inv = z > 1.0;
    if (inv) z = 1.0 / z;
    // Further reduce to [0, tan(pi/12)] using atan(z) = pi/6 + atan((z*sqrt3 - 1)/(z + sqrt3))
    bool shifted = z > 0.2679491924311227;
    if (shifted) {
        const double SQRT3 = 1.7320508075688772;
        z = (z * SQRT3 - 1.0) / (z + SQRT3);
    }
    double z2 = z * z;
    double term = z;
    double sum = z;
    for (int k = 1; k <= 9; k++) {
        term = -term * z2;
        sum += term / (double)(2 * k + 1);
    }
    if (shifted) sum += PI / 6.0;
    if (inv) sum = HALF_PI - sum;
    return neg ? -sum : sum;
}

fn double atan2_f64(double y, double x) {
    if (x > 0.0) return atan_f64(y / x);
    if (x < 0.0) return y >= 0.0 ? atan_f64(y / x) + PI : atan_f64(y / x) - PI;
    if (y > 0.0) return HALF_PI;
    if (y < 0.0) return -HALF_PI;
    return 0.0;
}

fn double cross_f64(Point64 a, Point64 b, Point64 c) @inline {
    return (double)(b.x - a.x) * (double)(c.y - a.y) - (double)(b.y - a.y) * (double)(c.x - a.x);
}

// Compute exact intersection of segments (a1..a2) and (b1..b2) in double precision,
// clamped to the overlapping bounding box and rounded to fixed-point Point64.
fn bool intersect_segments(Point64 a1, Point64 a2, Point64 b1, Point64 b2, Point64* out_pt) {
    double dx1 = (double)(a2.x - a1.x);
    double dy1 = (double)(a2.y - a1.y);
    double dx2 = (double)(b2.x - b1.x);
    double dy2 = (double)(b2.y - b1.y);
    double det = dx1 * dy2 - dy1 * dx2;
    if (abs_f64(det) < 1e-9) return false;

    double qpx = (double)(b1.x - a1.x);
    double qpy = (double)(b1.y - a1.y);
    double t = (qpx * dy2 - qpy * dx2) / det;
    double u = (qpx * dy1 - qpy * dx1) / det;
    if (t < -1e-9 || t > 1.0 + 1e-9 || u < -1e-9 || u > 1.0 + 1e-9) {
        return false;
    }
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;

    out_pt.x = round_i64((double)a1.x + t * dx1);
    out_pt.y = round_i64((double)a1.y + t * dy1);
    return true;
}

// SIMD128 (f64x2) signed polygon area x2 + AABB reduction
fn double poly_area_and_bounds_simd(Point64* pts, int count, Rect64* out_rect) @noinline {
    if (count < 3) {
        out_rect.min_x = 0;
        out_rect.min_y = 0;
        out_rect.max_x = 0;
        out_rect.max_y = 0;
        return 0.0;
    }

    Long2 vmin = { pts[0].x, pts[0].y };
    Long2 vmax = { pts[0].x, pts[0].y };
    Double2 area_acc = { 0.0, 0.0 };

    for (int i = 0; i < count; i++) {
        Long2 cur = { pts[i].x, pts[i].y };
        if (cur[0] < vmin[0]) vmin[0] = cur[0];
        if (cur[1] < vmin[1]) vmin[1] = cur[1];
        if (cur[0] > vmax[0]) vmax[0] = cur[0];
        if (cur[1] > vmax[1]) vmax[1] = cur[1];

        int j = (i + 1 == count) ? 0 : i + 1;
        Double2 p0 = { (double)pts[i].x, (double)pts[i].y };
        Double2 p1 = { (double)pts[j].y, (double)pts[j].x };
        Double2 prod = p0 * p1;
        area_acc += prod;
    }

    out_rect.min_x = vmin[0];
    out_rect.min_y = vmin[1];
    out_rect.max_x = vmax[0];
    out_rect.max_y = vmax[1];
    return 0.5 * (area_acc[0] - area_acc[1]);
}

// SIMD128 (f64x2) batch affine transform on polygon points
fn void transform_points_simd(Point64* dst, Point64* src, int count, double m00, double m01, double m10, double m11, double tx, double ty) @noinline {
    Double2 row0 = { m00, m01 };
    Double2 row1 = { m10, m11 };
    Double2 trans = { tx, ty };
    for (int i = 0; i < count; i++) {
        Double2 p = { (double)src[i].x, (double)src[i].y };
        Double2 r0 = row0 * p;
        Double2 r1 = row1 * p;
        Double2 out = { r0[0] + r0[1], r1[0] + r1[1] };
        out += trans;
        dst[i].x = round_i64(out[0]);
        dst[i].y = round_i64(out[1]);
    }
}
