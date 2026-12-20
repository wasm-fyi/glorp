module costmap;

extern(C) @nogc nothrow:

enum uint MAP_W = 128;
enum uint MAP_H = 128;
enum uint MAP_CELLS = MAP_W * MAP_H;
enum uint MAX_CELL_RADIUS = 24;
enum uint LUT_STRIDE = MAX_CELL_RADIUS + 2;
enum uint MAX_DIST_SQ = MAX_CELL_RADIUS * MAX_CELL_RADIUS;

enum ubyte FREE_SPACE = 0;
enum ubyte MAX_NON_OBSTACLE = 252;
enum ubyte INSCRIBED_INFLATED_OBSTACLE = 253;
enum ubyte LETHAL_OBSTACLE = 254;
enum ubyte NO_INFORMATION = 255;

struct InflationParams {
    double resolution;          // meters per cell (e.g. 0.05)
    double inscribed_radius;    // robot inscribed circle radius (m)
    double circumscribed_radius;// robot circumscribed circle radius (m)
    double inflation_radius;    // max inflation distance (m)
    double cost_scaling_factor; // exponential decay steepness
    bool inflate_unknown;
}

struct InflationCache {
    uint cell_radius;
    ubyte[LUT_STRIDE * LUT_STRIDE] cached_costs;
    double[LUT_STRIDE * LUT_STRIDE] cached_dists;
}

double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

double fsqrt_d(double x_in) {
    if (x_in <= 0.0) return 0.0;
    double x = x_in;
    double scale = 1.0;
    while (x < 0.25) { x *= 4.0; scale *= 0.5; }
    while (x >= 4.0) { x *= 0.25; scale *= 2.0; }
    double g = 0.5 * (1.0 + x);
    for (int i = 0; i < 7; i++) {
        g = 0.5 * (g + x / g);
    }
    return g * scale;
}

double fexp_d(double x) {
    if (x < -40.0) return 0.0;
    if (x > 40.0) return 2.3538526683701998e17;
    enum double LN2 = 0.69314718055994530942;
    enum double INV_LN2 = 1.44269504088896340736;
    int k = cast(int)(x * INV_LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    // 11th-order Taylor on |r| <= ln(2)/2
    double sum = 1.0;
    double term = 1.0;
    for (int n = 1; n <= 11; n++) {
        term *= r / cast(double)n;
        sum += term;
    }
    if (k >= 0) {
        double p2 = 1.0;
        for (int i = 0; i < k; i++) p2 *= 2.0;
        return sum * p2;
    } else {
        double p2 = 1.0;
        for (int i = 0; i < -k; i++) p2 *= 0.5;
        return sum * p2;
    }
}

double fsin_d(double x_in) {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    enum double HALF_PI = 1.57079632679489661923;
    double x = x_in;
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    return x * (1.0 - x2 * (1.0/6.0 - x2 * (1.0/120.0 - x2 * (1.0/5040.0 - x2 / 362880.0))));
}

double fcos_d(double x) {
    return fsin_d(x + 1.57079632679489661923);
}

ubyte compute_inflation_cost(double dist_m, const InflationParams* p) {
    if (dist_m <= 1e-12) {
        return LETHAL_OBSTACLE;
    }
    if (dist_m <= p.inscribed_radius) {
        return INSCRIBED_INFLATED_OBSTACLE;
    }
    if (dist_m > p.inflation_radius) {
        return FREE_SPACE;
    }
    double factor = fexp_d(-p.cost_scaling_factor * (dist_m - p.inscribed_radius));
    int c = cast(int)(cast(double)MAX_NON_OBSTACLE * factor);
    if (c < 1) return 1;
    if (c > MAX_NON_OBSTACLE) return MAX_NON_OBSTACLE;
    return cast(ubyte)c;
}

void build_inflation_cache(InflationCache* cache, const InflationParams* p) {
    uint cr = cast(uint)(p.inflation_radius / p.resolution);
    if (cr > MAX_CELL_RADIUS) cr = MAX_CELL_RADIUS;
    cache.cell_radius = cr;

    for (uint dx = 0; dx <= cr + 1; dx++) {
        for (uint dy = 0; dy <= cr + 1; dy++) {
            double dist_m = fsqrt_d(cast(double)(dx * dx + dy * dy)) * p.resolution;
            uint idx = dx * LUT_STRIDE + dy;
            cache.cached_dists[idx] = dist_m;
            cache.cached_costs[idx] = compute_inflation_cost(dist_m, p);
        }
    }
}
