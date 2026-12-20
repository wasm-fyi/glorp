#include "shapes.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

Quat quat_from_axis_angle(Vec3 axis, double angle) {
    Vec3 u = normalize3(axis);
    double half = 0.5 * angle;
    double s = sin(half);
    return {cos(half), u.x * s, u.y * s, u.z * s};
}

Vec3 quat_rotate(Quat q, Vec3 v) {
    Vec3 u{q.x, q.y, q.z};
    Vec3 t = cross3(u, v) * 2.0;
    return v + t * q.w + cross3(u, t);
}

Vec3 quat_inv_rotate(Quat q, Vec3 v) {
    Quat inv{q.w, -q.x, -q.y, -q.z};
    return quat_rotate(inv, v);
}

static Vec3 support_local(const ConvexShape &s, Vec3 d) {
    switch (s.kind) {
    case ShapeKind::Box:
        return {
            d.x >= 0.0 ? s.half_extents.x : -s.half_extents.x,
            d.y >= 0.0 ? s.half_extents.y : -s.half_extents.y,
            d.z >= 0.0 ? s.half_extents.z : -s.half_extents.z
        };
    case ShapeKind::Ellipsoid: {
        double ax = s.half_extents.x * d.x;
        double ay = s.half_extents.y * d.y;
        double az = s.half_extents.z * d.z;
        double norm = sqrt(ax * ax + ay * ay + az * az);
        if (norm < 1e-15) return {s.half_extents.x, 0.0, 0.0};
        return {
            (s.half_extents.x * ax) / norm,
            (s.half_extents.y * ay) / norm,
            (s.half_extents.z * az) / norm
        };
    }
    case ShapeKind::Capsule: {
        double r = s.half_extents.x;
        double hh = s.half_extents.y;
        Vec3 dn = normalize3(d);
        Vec3 p = dn * r;
        p.y += (d.y >= 0.0) ? hh : -hh;
        return p;
    }
    case ShapeKind::Cylinder: {
        double r = s.half_extents.x;
        double hh = s.half_extents.y;
        double xz = sqrt(d.x * d.x + d.z * d.z);
        double px = (xz > 1e-15) ? (r * d.x / xz) : r;
        double pz = (xz > 1e-15) ? (r * d.z / xz) : 0.0;
        double py = (d.y >= 0.0) ? hh : -hh;
        return {px, py, pz};
    }
    case ShapeKind::Polyhedron: {
        // SIMD128-accelerated support-dot scan using 2-wide f64x2 lanes
        int32_t n = s.num_verts;
        const Vec3 *pts = s.verts;
        double best_d = -1e30;
        int32_t best_i = 0;

        v128_t dx_v = wasm_f64x2_splat(d.x);
        v128_t dy_v = wasm_f64x2_splat(d.y);
        v128_t dz_v = wasm_f64x2_splat(d.z);

        int32_t i = 0;
        for (; i + 1 < n; i += 2) {
            v128_t px = wasm_f64x2_make(pts[i].x, pts[i + 1].x);
            v128_t py = wasm_f64x2_make(pts[i].y, pts[i + 1].y);
            v128_t pz = wasm_f64x2_make(pts[i].z, pts[i + 1].z);
            v128_t dots = wasm_f64x2_add(
                wasm_f64x2_mul(px, dx_v),
                wasm_f64x2_add(wasm_f64x2_mul(py, dy_v), wasm_f64x2_mul(pz, dz_v))
            );
            double d0 = wasm_f64x2_extract_lane(dots, 0);
            double d1 = wasm_f64x2_extract_lane(dots, 1);
            if (d0 > best_d) { best_d = d0; best_i = i; }
            if (d1 > best_d) { best_d = d1; best_i = i + 1; }
        }
        for (; i < n; i++) {
            double dp = dot3(pts[i], d);
            if (dp > best_d) { best_d = dp; best_i = i; }
        }
        return pts[best_i];
    }
    }
    return {0.0, 0.0, 0.0};
}

Vec3 shape_support_world(const ConvexShape &s, Vec3 dir_world) {
    Vec3 d_local = quat_inv_rotate(s.rot, dir_world);
    Vec3 p_local = support_local(s, d_local);
    return s.center + quat_rotate(s.rot, p_local);
}

static double rand_unit(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng);
    return (double)((z >> 11) & 0x1FFFFFFFFFFFFFULL) / 9007199254740992.0;
}

ConvexShape make_random_polyhedron(int32_t nverts, Vec3 center, Quat rot, double scale, uint64_t *rng) {
    ConvexShape s;
    s.kind = ShapeKind::Polyhedron;
    s.center = center;
    s.rot = rot;
    s.half_extents = {scale, scale, scale};
    s.num_verts = nverts;
    s.verts = (Vec3 *)glorp_malloc((size_t)nverts * sizeof(Vec3));
    for (int32_t i = 0; i < nverts; i++) {
        // Points on deformed ellipsoid shell so support function explores rich facets
        double z = rand_unit(rng) * 2.0 - 1.0;
        double phi = rand_unit(rng) * 6.2831853071795864769;
        double r_xy = sqrt(1.0 - z * z > 0.0 ? 1.0 - z * z : 0.0);
        double radial = scale * (0.75 + 0.35 * rand_unit(rng));
        s.verts[i] = {
            radial * r_xy * cos(phi) * 1.15,
            radial * z * 0.90,
            radial * r_xy * sin(phi) * 1.05
        };
    }
    return s;
}
