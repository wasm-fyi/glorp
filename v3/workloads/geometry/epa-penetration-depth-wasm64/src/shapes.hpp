#ifndef SHAPES_HPP
#define SHAPES_HPP

#include <stdint.h>
#include <math.h>

struct Vec3 {
    double x, y, z;
};

inline Vec3 v3(double x, double y, double z) { return {x, y, z}; }
inline Vec3 operator+(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 operator-(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 operator-(Vec3 a) { return {-a.x, -a.y, -a.z}; }
inline Vec3 operator*(Vec3 a, double s) { return {a.x * s, a.y * s, a.z * s}; }

inline double dot3(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 cross3(Vec3 a, Vec3 b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
inline double len2(Vec3 a) { return dot3(a, a); }
inline Vec3 normalize3(Vec3 a) {
    double l = sqrt(len2(a));
    return (l > 1e-15) ? Vec3{a.x / l, a.y / l, a.z / l} : Vec3{1.0, 0.0, 0.0};
}

struct Quat {
    double w, x, y, z;
};

Quat quat_from_axis_angle(Vec3 axis, double angle);
Vec3 quat_rotate(Quat q, Vec3 v);
Vec3 quat_inv_rotate(Quat q, Vec3 v);

enum class ShapeKind : int32_t {
    Box = 0,
    Ellipsoid = 1,
    Capsule = 2,
    Cylinder = 3,
    Polyhedron = 4
};

struct ConvexShape {
    ShapeKind kind;
    Vec3 center;
    Quat rot;
    Vec3 half_extents; // Box: (hx,hy,hz), Ellipsoid: (rx,ry,rz), Capsule: (radius, half_h, 0), Cylinder: (radius, half_h, 0)
    int32_t num_verts;
    Vec3 *verts;       // Local-space vertices for Polyhedron
};

Vec3 shape_support_world(const ConvexShape &s, Vec3 dir_world);
ConvexShape make_random_polyhedron(int32_t nverts, Vec3 center, Quat rot, double scale, uint64_t *rng);

#endif
