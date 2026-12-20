#include "ritter.hpp"
#include <math.h>

static inline const float *read_pos(const uint8_t *base, size_t idx, size_t stride) {
    return reinterpret_cast<const float *>(base + idx * stride);
}

static inline float dist2_p(const float *a, float bx, float by, float bz) {
    float dx = a[0] - bx;
    float dy = a[1] - by;
    float dz = a[2] - bz;
    return dx * dx + dy * dy + dz * dz;
}

BoundingSphere fit_ritter_sphere_strided(const uint8_t *base, size_t count, size_t stride_bytes) {
    BoundingSphere out{0.0f, 0.0f, 0.0f, 0.0f, 0, 0, 0};
    if (count == 0) return out;

    // Pass 1: Linear scan to find the 6 axis-extremal points
    size_t min_x = 0, max_x = 0;
    size_t min_y = 0, max_y = 0;
    size_t min_z = 0, max_z = 0;

    const float *p0 = read_pos(base, 0, stride_bytes);
    float min_xv = p0[0], max_xv = p0[0];
    float min_yv = p0[1], max_yv = p0[1];
    float min_zv = p0[2], max_zv = p0[2];

    for (size_t i = 1; i < count; i++) {
        const float *p = read_pos(base, i, stride_bytes);
        if (p[0] < min_xv) { min_xv = p[0]; min_x = i; }
        if (p[0] > max_xv) { max_xv = p[0]; max_x = i; }
        if (p[1] < min_yv) { min_yv = p[1]; min_y = i; }
        if (p[1] > max_yv) { max_yv = p[1]; max_y = i; }
        if (p[2] < min_zv) { min_zv = p[2]; min_z = i; }
        if (p[2] > max_zv) { max_zv = p[2]; max_z = i; }
    }

    const float *px_lo = read_pos(base, min_x, stride_bytes);
    const float *px_hi = read_pos(base, max_x, stride_bytes);
    const float *py_lo = read_pos(base, min_y, stride_bytes);
    const float *py_hi = read_pos(base, max_y, stride_bytes);
    const float *pz_lo = read_pos(base, min_z, stride_bytes);
    const float *pz_hi = read_pos(base, max_z, stride_bytes);

    float span_x2 = dist2_p(px_hi, px_lo[0], px_lo[1], px_lo[2]);
    float span_y2 = dist2_p(py_hi, py_lo[0], py_lo[1], py_lo[2]);
    float span_z2 = dist2_p(pz_hi, pz_lo[0], pz_lo[1], pz_lo[2]);

    size_t idx_a = min_x, idx_b = max_x;
    const float *pa = px_lo, *pb = px_hi;
    if (span_y2 > span_x2 && span_y2 >= span_z2) {
        idx_a = min_y; idx_b = max_y; pa = py_lo; pb = py_hi;
    } else if (span_z2 > span_x2 && span_z2 > span_y2) {
        idx_a = min_z; idx_b = max_z; pa = pz_lo; pb = pz_hi;
    }

    float cx = 0.5f * (pa[0] + pb[0]);
    float cy = 0.5f * (pa[1] + pb[1]);
    float cz = 0.5f * (pa[2] + pb[2]);
    float rad = 0.5f * sqrtf(dist2_p(pb, pa[0], pa[1], pa[2]));
    float rad2 = rad * rad;

    // Pass 2: Expand sphere iteratively to enclose every strided vertex
    size_t expansions = 0;
    for (size_t i = 0; i < count; i++) {
        const float *p = read_pos(base, i, stride_bytes);
        float dx = p[0] - cx;
        float dy = p[1] - cy;
        float dz = p[2] - cz;
        float d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > rad2) {
            float d = sqrtf(d2);
            float new_rad = 0.5f * (rad + d);
            float k = (new_rad - rad) / d;
            cx += dx * k;
            cy += dy * k;
            cz += dz * k;
            rad = new_rad;
            rad2 = rad * rad;
            expansions++;
        }
    }

    out.cx = cx;
    out.cy = cy;
    out.cz = cz;
    out.radius = rad;
    out.extremal_a = idx_a;
    out.extremal_b = idx_b;
    out.expansions = expansions;
    return out;
}

bool verify_sphere_containment(const BoundingSphere &s, const uint8_t *base, size_t count, size_t stride_bytes) {
    float tol = s.radius * 1.0001f + 1e-4f;
    float tol2 = tol * tol;
    for (size_t i = 0; i < count; i++) {
        const float *p = read_pos(base, i, stride_bytes);
        if (dist2_p(p, s.cx, s.cy, s.cz) > tol2) {
            return false;
        }
    }
    return true;
}
