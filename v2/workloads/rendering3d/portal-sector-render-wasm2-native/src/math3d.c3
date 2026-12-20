module math3d;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

fn double abs_f(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double min_f(double a, double b) @inline {
    return a < b ? a : b;
}

fn double max_f(double a, double b) @inline {
    return a > b ? a : b;
}

fn double clamp_f(double v, double lo, double hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn int min_i(int a, int b) @inline {
    return a < b ? a : b;
}

fn int max_i(int a, int b) @inline {
    return a > b ? a : b;
}

fn int clamp_i(int v, int lo, int hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn double wrap_angle(double a) {
    while (a > PI) a -= TWO_PI;
    while (a < -PI) a += TWO_PI;
    return a;
}

fn double sin_approx(double x) {
    x = wrap_angle(x);
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 7; i++) {
        double d1 = (double)(2 * i);
        double d2 = (double)(2 * i + 1);
        term = -term * x2 / (d1 * d2);
        sum += term;
    }
    return sum;
}

fn double cos_approx(double x) {
    return sin_approx(x + HALF_PI);
}

fn double sqrt_approx(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

struct Vec2 {
    double x;
    double z;
}

struct Camera {
    double x;
    double y;
    double z;
    double yaw;
    double sin_y;
    double cos_y;
    double focal_x;
    double focal_y;
    int sector_id;
}

fn void camera_init(Camera* cam, double x, double y, double z, double yaw, int sector_id, double w, double h) {
    cam.x = x;
    cam.y = y;
    cam.z = z;
    cam.yaw = yaw;
    cam.sin_y = sin_approx(yaw);
    cam.cos_y = cos_approx(yaw);
    cam.focal_x = w * 0.65;
    cam.focal_y = h * 0.78;
    cam.sector_id = sector_id;
}

// Transform world (wx, wz) into camera space (cx right, cz forward)
fn Vec2 world_to_cam(Camera* cam, double wx, double wz) @inline {
    double dx = wx - cam.x;
    double dz = wz - cam.z;
    // yaw=0 looks along +Z, positive yaw turns right (+X)
    double cx = dx * cam.cos_y - dz * cam.sin_y;
    double cz = dx * cam.sin_y + dz * cam.cos_y;
    return (Vec2) { .x = cx, .z = cz };
}
