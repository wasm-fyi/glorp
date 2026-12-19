#include <wasm_simd128.h>
#include <math.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

/*
 * Adaptive cartographic geo-projection pipeline (d3-geo style):
 *  - Spherical oblique rotation
 *  - Antimeridian (+-180 deg) polygon clipping & ring splitting
 *  - Adaptive great-circle geodesic resampling with explicit midpoint stack
 *  - Albers Equal-Area Conic & Web Mercator projections
 *  - Relaxed-SIMD viewport affine transform + Wasm 3.0 exception singularity guard
 */

extern int32_t geo_guard_proj(int32_t kind, int32_t idx);

#define PI_D 3.14159265358979323846
#define HALF_PI_D 1.57079632679489661923
#define DEG2RAD (PI_D / 180.0)

typedef struct {
    double lon; /* radians [-pi, pi] */
    double lat; /* radians [-pi/2, pi/2] */
} GeoPt;

typedef struct {
    float x;
    float y;
} ScreenPt;

typedef struct {
    double n;
    double c;
    double rho0;
    double lambda0;
    double scale;
    double tx;
    double ty;
    int is_mercator;
} GeoProj;

typedef struct {
    double l0, p0, x0, y0;
    double l1, p1, x1, y1;
    int depth;
} MidptFrame;

static double wrap_lon(double lon) {
    while (lon > PI_D) lon -= 2.0 * PI_D;
    while (lon < -PI_D) lon += 2.0 * PI_D;
    return lon;
}

static GeoProj make_albers(double lon0_deg, double lat0_deg,
                           double lat1_deg, double lat2_deg,
                           double scale, double tx, double ty) {
    double phi0 = lat0_deg * DEG2RAD;
    double phi1 = lat1_deg * DEG2RAD;
    double phi2 = lat2_deg * DEG2RAD;
    double sin1 = sin(phi1);
    double cos1 = cos(phi1);
    double n = 0.5 * (sin1 + sin(phi2));
    double c = cos1 * cos1 + 2.0 * n * sin1;
    double rho0 = sqrt(c - 2.0 * n * sin(phi0)) / n;
    GeoProj p = { n, c, rho0, lon0_deg * DEG2RAD, scale, tx, ty, 0 };
    return p;
}

static GeoProj make_mercator(double lon0_deg, double scale, double tx, double ty) {
    GeoProj p = { 0.0, 0.0, 0.0, lon0_deg * DEG2RAD, scale, tx, ty, 1 };
    return p;
}

static GeoPt rotate_spherical(GeoPt pt, double d_lon, double d_lat) {
    double lam = wrap_lon(pt.lon + d_lon);
    double phi = pt.lat;
    if (fabs(d_lat) < 1e-12) {
        GeoPt out = { lam, phi };
        return out;
    }
    double cphi = cos(phi);
    double x = cos(lam) * cphi;
    double y = sin(lam) * cphi;
    double z = sin(phi);
    double cd = cos(d_lat);
    double sd = sin(d_lat);
    double nx = x * cd + z * sd;
    double nz = z * cd - x * sd;
    if (nz > 1.0) nz = 1.0;
    if (nz < -1.0) nz = -1.0;
    GeoPt out = { atan2(y, nx), atan2(nz, sqrt(nx * nx + y * y)) };
    return out;
}

static void project_raw(const GeoProj *proj, double lon, double lat,
                        double *ox, double *oy, int idx, int *exn_hits) {
    if (proj->is_mercator) {
        int kind = 0;
        if (fabs(lat) > 1.4844222297453322) { /* > 85.0511 deg */
            kind = 1;
            lat = (lat > 0.0) ? 1.4844222297453322 : -1.4844222297453322;
        }
        int status = geo_guard_proj(kind, idx);
        if (status != 0) (*exn_hits)++;
        double x = wrap_lon(lon - proj->lambda0);
        double y = log(tan(PI_D * 0.25 + lat * 0.5));
        *ox = proj->tx + proj->scale * x;
        *oy = proj->ty - proj->scale * y;
    } else {
        double dlam = wrap_lon(lon - proj->lambda0);
        int kind = (fabs(dlam) > PI_D - 1e-5 && lat < -1.45) ? 2 : 0;
        int status = geo_guard_proj(kind, idx);
        if (status != 0) (*exn_hits)++;
        double inside = proj->c - 2.0 * proj->n * sin(lat);
        if (inside < 0.0) inside = 0.0;
        double rho = sqrt(inside) / proj->n;
        double theta = proj->n * dlam;
        *ox = proj->tx + proj->scale * (rho * sin(theta));
        *oy = proj->ty - proj->scale * (proj->rho0 - rho * cos(theta));
    }
}

/* Antimeridian crossing latitude along great circle */
static double antimeridian_intersect_lat(double lon0, double lat0, double lon1, double lat1) {
    double cos_p0 = cos(lat0);
    double cos_p1 = cos(lat1);
    double sin_p0 = sin(lat0);
    double sin_p1 = sin(lat1);
    double sin_dl = sin(lon0 - lon1);
    double denom = sin(lon0) * cos_p0 * sin_p1 - sin(lon1) * sin_p0 * cos_p1;
    double num = cos_p0 * cos_p1 * sin_dl;
    if (fabs(num) < 1e-12 && fabs(denom) < 1e-12) {
        return 0.5 * (lat0 + lat1);
    }
    return atan2(sin_p0 * cos_p1 * sin(lon1) - sin_p1 * cos_p0 * sin(lon0),
                 cos_p0 * cos_p1 * sin_dl);
}

static int clip_antimeridian_ring(const GeoPt *in, int n,
                                  GeoPt *out_pts, int *seg_starts, int *seg_lens,
                                  int max_segs) {
    if (n < 2) return 0;
    int num_segs = 0;
    int out_count = 0;
    int cur_start = 0;

    for (int i = 0; i < n; i++) {
        GeoPt a = in[i];
        GeoPt b = in[(i + 1) % n];
        out_pts[out_count++] = a;

        double dl = b.lon - a.lon;
        if (fabs(dl) > PI_D) {
            double phi_cross = antimeridian_intersect_lat(a.lon, a.lat, b.lon, b.lat);
            double sign_a = (a.lon >= 0.0) ? 1.0 : -1.0;
            GeoPt edge_exit = { sign_a * PI_D, phi_cross };
            GeoPt edge_enter = { -sign_a * PI_D, phi_cross };
            out_pts[out_count++] = edge_exit;

            if (num_segs < max_segs) {
                seg_starts[num_segs] = cur_start;
                seg_lens[num_segs] = out_count - cur_start;
                num_segs++;
            }
            cur_start = out_count;
            out_pts[out_count++] = edge_enter;
        }
    }

    if (num_segs < max_segs && out_count > cur_start) {
        seg_starts[num_segs] = cur_start;
        seg_lens[num_segs] = out_count - cur_start;
        num_segs++;
    }
    return num_segs;
}

static int adaptive_resample_segment(const GeoProj *proj,
                                     const GeoPt *pts, int n,
                                     ScreenPt *out, int max_out,
                                     double tol2, int *exn_hits) {
    if (n < 2 || max_out < 2) return 0;
    MidptFrame *stack = (MidptFrame *)glorp_malloc(256 * sizeof(MidptFrame));
    int count = 0;

    double px0, py0;
    project_raw(proj, pts[0].lon, pts[0].lat, &px0, &py0, 0, exn_hits);
    out[count].x = (float)px0;
    out[count].y = (float)py0;
    count++;

    for (int i = 0; i + 1 < n; i++) {
        double l0 = pts[i].lon, p0 = pts[i].lat;
        double l1 = pts[i + 1].lon, p1 = pts[i + 1].lat;
        double sx0, sy0, sx1, sy1;
        project_raw(proj, l0, p0, &sx0, &sy0, i, exn_hits);
        project_raw(proj, l1, p1, &sx1, &sy1, i + 1, exn_hits);

        int sp = 0;
        stack[sp++] = (MidptFrame){ l0, p0, sx0, sy0, l1, p1, sx1, sy1, 0 };

        while (sp > 0) {
            MidptFrame f = stack[--sp];
            double dx = f.x1 - f.x0;
            double dy = f.y1 - f.y0;
            double d2 = dx * dx + dy * dy;

            if (f.depth < 7 && d2 > tol2 && sp + 2 < 256) {
                /* Great-circle spherical midpoint */
                double cp0 = cos(f.p0), cp1 = cos(f.p1);
                double vx = cos(f.l0) * cp0 + cos(f.l1) * cp1;
                double vy = sin(f.l0) * cp0 + sin(f.l1) * cp1;
                double vz = sin(f.p0) + sin(f.p1);
                double norm = sqrt(vx * vx + vy * vy + vz * vz);
                if (norm > 1e-12) {
                    double lm = atan2(vy, vx);
                    double pm = atan2(vz, sqrt(vx * vx + vy * vy));
                    double xm, ym;
                    project_raw(proj, lm, pm, &xm, &ym, f.depth + i, exn_hits);

                    double mx = xm - f.x0;
                    double my = ym - f.y0;
                    double cross = mx * dy - my * dx;
                    double perp2 = (cross * cross) / (d2 + 1e-12);

                    if (perp2 > tol2 || f.depth < 2) {
                        stack[sp++] = (MidptFrame){ lm, pm, xm, ym, f.l1, f.p1, f.x1, f.y1, f.depth + 1 };
                        stack[sp++] = (MidptFrame){ f.l0, f.p0, f.x0, f.y0, lm, pm, xm, ym, f.depth + 1 };
                        continue;
                    }
                }
            }
            if (count < max_out) {
                out[count].x = (float)f.x1;
                out[count].y = (float)f.y1;
                count++;
            }
        }
    }
    return count;
}

static uint64_t viewport_transform_and_hash(ScreenPt *pts, int n,
                                            float sx, float sy, float ox, float oy,
                                            uint64_t h) {
    v128_t vscale = wasm_f32x4_make(sx, sy, sx, sy);
    v128_t voff   = wasm_f32x4_make(ox, oy, ox, oy);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t xy = wasm_v128_load(&pts[i]);
        v128_t res = wasm_f32x4_relaxed_madd(xy, vscale, voff);
        wasm_v128_store(&pts[i], res);
        v128_t q = wasm_i32x4_relaxed_trunc_f32x4(
            wasm_f32x4_mul(res, wasm_f32x4_splat(16.0f)));
        int32_t lanes[4];
        wasm_v128_store(lanes, q);
        h = XXH64(lanes, sizeof(lanes), h);
    }
    for (; i < n; i++) {
        pts[i].x = pts[i].x * sx + ox;
        pts[i].y = pts[i].y * sy + oy;
        int32_t qx = (int32_t)(pts[i].x * 16.0f);
        int32_t qy = (int32_t)(pts[i].y * 16.0f);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qx << 32) | (uint32_t)qy);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* Realistic cartographic polygon rings (degrees):
     * 0: Trans-Pacific Aleutian/Bering polygon crossing +-180 deg
     * 1: North America bounding polygon
     * 2: High-latitude Antarctic arc triggering polar/antipodal guard
     * 3: Equatorial Atlantic-to-Indian geodesic swath
     */
    static const double poly0[][2] = {
        { 165.0, 52.0 }, { 176.0, 55.0 }, { -172.0, 62.0 }, { -156.0, 70.0 },
        { -164.0, 56.0 }, { -178.0, 51.0 }, { 171.0, 48.0 }
    };
    static const double poly1[][2] = {
        { -125.0, 48.0 }, { -95.0, 49.0 }, { -67.0, 45.0 }, { -80.0, 25.0 },
        { -97.0, 26.0 }, { -117.0, 32.0 }, { -124.0, 40.0 }
    };
    static const double poly2[][2] = {
        { -170.0, -78.0 }, { -60.0, -86.5 }, { 45.0, -88.0 }, { 150.0, -82.0 },
        { 179.9, -86.0 }
    };
    static const double poly3[][2] = {
        { -40.0, 12.0 }, { 12.0, 6.0 }, { 52.0, -4.0 }, { 38.0, -32.0 },
        { -18.0, -35.0 }, { -48.0, -14.0 }
    };

    const double (*polys[4])[2] = { poly0, poly1, poly2, poly3 };
    const int poly_lens[4] = { 7, 7, 5, 6 };

    GeoProj projs[2];
    projs[0] = make_albers(-96.0, 37.5, 29.5, 45.5, 620.0, 480.0, 260.0);
    projs[1] = make_mercator(10.0, 180.0, 480.0, 300.0);

    GeoPt *ring_in  = (GeoPt *)glorp_malloc(64 * sizeof(GeoPt));
    GeoPt *clipped  = (GeoPt *)glorp_malloc(128 * sizeof(GeoPt));
    ScreenPt *spts  = (ScreenPt *)glorp_malloc(2048 * sizeof(ScreenPt));
    int seg_starts[16], seg_lens[16];

    uint64_t h = 14695981039346656037ULL;
    int exn_hits = 0;
    int total_vertices = 0;

    for (int pj = 0; pj < 2; pj++) {
        for (int pi = 0; pi < 4; pi++) {
            int n = poly_lens[pi];
            for (int k = 0; k < n; k++) {
                GeoPt g = { polys[pi][k][0] * DEG2RAD, polys[pi][k][1] * DEG2RAD };
                ring_in[k] = rotate_spherical(g, pj * 0.35, pj * 0.08);
            }
            int n_segs = clip_antimeridian_ring(ring_in, n, clipped, seg_starts, seg_lens, 16);
            for (int si = 0; si < n_segs; si++) {
                int cnt = adaptive_resample_segment(
                    &projs[pj], clipped + seg_starts[si], seg_lens[si],
                    spts, 2048, 0.75, &exn_hits);
                total_vertices += cnt;
                h = viewport_transform_and_hash(spts, cnt, 1.05f, 1.05f, 12.0f, -8.0f, h);
            }
        }
    }

    h = glorp_fnv1a64_u64(h, (uint64_t)total_vertices);
    h = glorp_fnv1a64_u64(h, (uint64_t)exn_hits);
    return h;
}
