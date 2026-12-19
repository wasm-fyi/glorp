#ifndef SO3_MATH_HPP
#define SO3_MATH_HPP

#include <math.h>
#include <stdint.h>
#include <wasm_simd128.h>

struct Vec3 {
    double x, y, z;

    Vec3 operator+(const Vec3 &o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(const Vec3 &o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator-() const { return {-x, -y, -z}; }
    Vec3 operator*(double s) const { return {x * s, y * s, z * s}; }
};

inline Vec3 operator*(double s, const Vec3 &v) { return {v.x * s, v.y * s, v.z * s}; }

inline double dot(const Vec3 &a, const Vec3 &b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 cross(const Vec3 &a, const Vec3 &b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

inline double norm(const Vec3 &v) {
    return sqrt(dot(v, v));
}

inline Vec3 normalize(const Vec3 &v) {
    double n = norm(v);
    return (n > 1e-12) ? (v * (1.0 / n)) : Vec3{0.0, 0.0, 1.0};
}

/* 3x3 Matrix with 4-column padding for aligned f64x2 SIMD128 arithmetic */
struct alignas(16) Mat3 {
    double m[3][4];

    static Mat3 identity() {
        Mat3 r{};
        r.m[0][0] = 1.0; r.m[1][1] = 1.0; r.m[2][2] = 1.0;
        return r;
    }

    Mat3 transpose() const {
        Mat3 r{};
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                r.m[i][j] = m[j][i];
        return r;
    }

    Vec3 col(int j) const {
        return {m[0][j], m[1][j], m[2][j]};
    }
};

inline Mat3 mat_mul(const Mat3 &A, const Mat3 &B) {
    Mat3 C{};
    for (int i = 0; i < 3; ++i) {
        v128_t c01 = wasm_f64x2_splat(0.0);
        v128_t c23 = wasm_f64x2_splat(0.0);
        for (int k = 0; k < 3; ++k) {
            v128_t a = wasm_f64x2_splat(A.m[i][k]);
            v128_t b01 = wasm_v128_load(&B.m[k][0]);
            v128_t b23 = wasm_v128_load(&B.m[k][2]);
            c01 = wasm_f64x2_add(c01, wasm_f64x2_mul(a, b01));
            c23 = wasm_f64x2_add(c23, wasm_f64x2_mul(a, b23));
        }
        wasm_v128_store(&C.m[i][0], c01);
        wasm_v128_store(&C.m[i][2], c23);
    }
    return C;
}

inline Vec3 mat_vec(const Mat3 &A, const Vec3 &v) {
    return {
        A.m[0][0] * v.x + A.m[0][1] * v.y + A.m[0][2] * v.z,
        A.m[1][0] * v.x + A.m[1][1] * v.y + A.m[1][2] * v.z,
        A.m[2][0] * v.x + A.m[2][1] * v.y + A.m[2][2] * v.z
    };
}

inline Mat3 mat_sub(const Mat3 &A, const Mat3 &B) {
    Mat3 C{};
    for (int i = 0; i < 3; ++i) {
        v128_t r0 = wasm_f64x2_sub(wasm_v128_load(&A.m[i][0]), wasm_v128_load(&B.m[i][0]));
        v128_t r1 = wasm_f64x2_sub(wasm_v128_load(&A.m[i][2]), wasm_v128_load(&B.m[i][2]));
        wasm_v128_store(&C.m[i][0], r0);
        wasm_v128_store(&C.m[i][2], r1);
    }
    return C;
}

inline Mat3 hat(const Vec3 &w) {
    Mat3 S{};
    S.m[0][1] = -w.z; S.m[0][2] =  w.y;
    S.m[1][0] =  w.z; S.m[1][2] = -w.x;
    S.m[2][0] = -w.y; S.m[2][1] =  w.x;
    return S;
}

inline Vec3 vee(const Mat3 &S) {
    return {
        0.5 * (S.m[2][1] - S.m[1][2]),
        0.5 * (S.m[0][2] - S.m[2][0]),
        0.5 * (S.m[1][0] - S.m[0][1])
    };
}

inline Mat3 rodrigues_exp(const Vec3 &phi) {
    double th = norm(phi);
    if (th < 1e-11) {
        Mat3 S = hat(phi);
        Mat3 S2 = mat_mul(S, S);
        Mat3 R = Mat3::identity();
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                R.m[i][j] += S.m[i][j] + 0.5 * S2.m[i][j];
        return R;
    }
    Vec3 u = phi * (1.0 / th);
    Mat3 K = hat(u);
    Mat3 K2 = mat_mul(K, K);
    double s = sin(th);
    double c = 1.0 - cos(th);
    Mat3 R = Mat3::identity();
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j)
            R.m[i][j] += s * K.m[i][j] + c * K2.m[i][j];
    return R;
}

inline Mat3 orthonormalize_so3(const Mat3 &R) {
    Vec3 c0 = normalize(R.col(0));
    Vec3 c2 = normalize(cross(c0, R.col(1)));
    Vec3 c1 = cross(c2, c0);
    Mat3 Out{};
    Out.m[0][0] = c0.x; Out.m[1][0] = c0.y; Out.m[2][0] = c0.z;
    Out.m[0][1] = c1.x; Out.m[1][1] = c1.y; Out.m[2][1] = c1.z;
    Out.m[0][2] = c2.x; Out.m[1][2] = c2.y; Out.m[2][2] = c2.z;
    return Out;
}

#endif
