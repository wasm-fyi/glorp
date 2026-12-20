#include "block_solver.hpp"

static inline void applyBodyImpulse(
    Body& A, Body& B,
    const Vec4& impulse,
    const Vec4& rA, const Vec4& rB
) {
    v128_t imp = impulse.load();
    if (A.invMass > 0.0f) {
        A.vel.store(wasm_f32x4_sub(A.vel.load(), wasm_f32x4_mul(imp, wasm_f32x4_splat(A.invMass))));
        Vec4 torqA = cross3(rA, impulse);
        A.angVel.store(wasm_f32x4_sub(A.angVel.load(), wasm_f32x4_mul(torqA.load(), A.invInertia.load())));
    }
    if (B.invMass > 0.0f) {
        B.vel.store(wasm_f32x4_add(B.vel.load(), wasm_f32x4_mul(imp, wasm_f32x4_splat(B.invMass))));
        Vec4 torqB = cross3(rB, impulse);
        B.angVel.store(wasm_f32x4_add(B.angVel.load(), wasm_f32x4_mul(torqB.load(), B.invInertia.load())));
    }
}

static inline Vec4 relativePointVelocity(const Body& A, const Body& B, const Vec4& rA, const Vec4& rB) {
    Vec4 vB = B.vel + cross3(B.angVel, rB);
    Vec4 vA = A.vel + cross3(A.angVel, rA);
    return vB - vA;
}

static inline float effectiveMassAlong(
    const Body& A, const Body& B,
    const Vec4& rA, const Vec4& rB,
    const Vec4& dir
) {
    Vec4 rnA = cross3(rA, dir);
    Vec4 rnB = cross3(rB, dir);
    float k = A.invMass + B.invMass
        + dot3(rnA, mulDiag(rnA, A.invInertia))
        + dot3(rnB, mulDiag(rnB, B.invInertia));
    return k;
}

void precomputeBlockManifolds(Body* bodies, TwoPointManifold* manifolds, int32_t count, float dt) {
    constexpr float kSlop = 0.005f;
    constexpr float kBaumgarte = 0.22f;
    constexpr float kMaxCond = 1000.0f;
    const float invDt = 1.0f / dt;

    for (int32_t i = 0; i < count; i++) {
        TwoPointManifold& m = manifolds[i];
        const Body& A = bodies[m.bodyA];
        const Body& B = bodies[m.bodyB];

        m.blockValid = false;

        for (int32_t p = 0; p < m.pointCount; p++) {
            ContactPoint& cp = m.pts[p];
            float kn = effectiveMassAlong(A, B, cp.rA, cp.rB, m.normal);
            float kt1 = effectiveMassAlong(A, B, cp.rA, cp.rB, m.tangent1);
            float kt2 = effectiveMassAlong(A, B, cp.rA, cp.rB, m.tangent2);

            cp.normalMass = (kn > 1e-8f) ? (1.0f / kn) : 0.0f;
            cp.tangentMass1 = (kt1 > 1e-8f) ? (1.0f / kt1) : 0.0f;
            cp.tangentMass2 = (kt2 > 1e-8f) ? (1.0f / kt2) : 0.0f;

            Vec4 dv = relativePointVelocity(A, B, cp.rA, cp.rB);
            float vn = dot3(dv, m.normal);

            float pen = -cp.separation - kSlop;
            float baum = (pen > 0.0f) ? (kBaumgarte * invDt * pen) : 0.0f;
            float rest = (vn < -1.0f) ? (-m.restitution * vn) : 0.0f;
            cp.velocityBias = baum > rest ? baum : rest;
        }

        if (m.pointCount == 2) {
            const ContactPoint& p1 = m.pts[0];
            const ContactPoint& p2 = m.pts[1];

            Vec4 rnA1 = cross3(p1.rA, m.normal);
            Vec4 rnA2 = cross3(p2.rA, m.normal);
            Vec4 rnB1 = cross3(p1.rB, m.normal);
            Vec4 rnB2 = cross3(p2.rB, m.normal);

            float k11 = A.invMass + B.invMass
                + dot3(rnA1, mulDiag(rnA1, A.invInertia))
                + dot3(rnB1, mulDiag(rnB1, B.invInertia));
            float k22 = A.invMass + B.invMass
                + dot3(rnA2, mulDiag(rnA2, A.invInertia))
                + dot3(rnB2, mulDiag(rnB2, B.invInertia));
            float k12 = A.invMass + B.invMass
                + dot3(rnA1, mulDiag(rnA2, A.invInertia))
                + dot3(rnB1, mulDiag(rnB2, B.invInertia));

            float det = k11 * k22 - k12 * k12;
            if (k11 > 1e-8f && det > 1e-10f && (k11 * k11) < kMaxCond * det) {
                float invDet = 1.0f / det;
                m.k11 = k11;
                m.k12 = k12;
                m.k22 = k22;
                m.invK11 = k22 * invDet;
                m.invK12 = -k12 * invDet;
                m.invK22 = k11 * invDet;
                m.blockValid = true;
            }
        }
    }
}

void warmStartManifolds(Body* bodies, TwoPointManifold* manifolds, int32_t count) {
    for (int32_t i = 0; i < count; i++) {
        TwoPointManifold& m = manifolds[i];
        Body& A = bodies[m.bodyA];
        Body& B = bodies[m.bodyB];

        for (int32_t p = 0; p < m.pointCount; p++) {
            ContactPoint& cp = m.pts[p];
            cp.jN *= 0.85f;
            cp.jT1 *= 0.85f;
            cp.jT2 *= 0.85f;
            Vec4 P = m.normal * cp.jN + m.tangent1 * cp.jT1 + m.tangent2 * cp.jT2;
            applyBodyImpulse(A, B, P, cp.rA, cp.rB);
        }
    }
}

static inline float clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

void solveTwoPointContacts(Body* bodies, TwoPointManifold* manifolds, int32_t count, int32_t iters, SolverStats& stats) {
    for (int32_t iter = 0; iter < iters; iter++) {
        for (int32_t i = 0; i < count; i++) {
            TwoPointManifold& m = manifolds[i];
            Body& A = bodies[m.bodyA];
            Body& B = bodies[m.bodyB];

            // 1. Solve tangential friction (2 orthogonal directions per contact point)
            for (int32_t p = 0; p < m.pointCount; p++) {
                ContactPoint& cp = m.pts[p];
                Vec4 dv = relativePointVelocity(A, B, cp.rA, cp.rB);
                float vt1 = dot3(dv, m.tangent1);
                float vt2 = dot3(dv, m.tangent2);

                float dj1 = -vt1 * cp.tangentMass1;
                float dj2 = -vt2 * cp.tangentMass2;

                float maxFriction = m.friction * cp.jN;
                float newT1 = cp.jT1 + dj1;
                float newT2 = cp.jT2 + dj2;
                float magSq = newT1 * newT1 + newT2 * newT2;
                if (magSq > maxFriction * maxFriction && magSq > 1e-12f) {
                    float scale = maxFriction / sqrtf(magSq);
                    newT1 *= scale;
                    newT2 *= scale;
                }

                float d1 = newT1 - cp.jT1;
                float d2 = newT2 - cp.jT2;
                cp.jT1 = newT1;
                cp.jT2 = newT2;

                Vec4 P = m.tangent1 * d1 + m.tangent2 * d2;
                applyBodyImpulse(A, B, P, cp.rA, cp.rB);
            }

            // 2. Solve normal constraints (2x2 simultaneous block LCP if valid)
            if (!m.blockValid) {
                stats.scalarFallbacks++;
                for (int32_t p = 0; p < m.pointCount; p++) {
                    ContactPoint& cp = m.pts[p];
                    Vec4 dv = relativePointVelocity(A, B, cp.rA, cp.rB);
                    float vn = dot3(dv, m.normal);
                    float dj = -(vn - cp.velocityBias) * cp.normalMass;
                    float oldJ = cp.jN;
                    float newJ = (oldJ + dj > 0.0f) ? (oldJ + dj) : 0.0f;
                    float dJ = newJ - oldJ;
                    cp.jN = newJ;
                    stats.residualEnergy += (double)(dJ * dJ);
                    applyBodyImpulse(A, B, m.normal * dJ, cp.rA, cp.rB);
                }
                continue;
            }

            ContactPoint& cp1 = m.pts[0];
            ContactPoint& cp2 = m.pts[1];

            Vec4 dv1 = relativePointVelocity(A, B, cp1.rA, cp1.rB);
            Vec4 dv2 = relativePointVelocity(A, B, cp2.rA, cp2.rB);
            float vn1 = dot3(dv1, m.normal) - cp1.velocityBias;
            float vn2 = dot3(dv2, m.normal) - cp2.velocityBias;

            float a1 = cp1.jN;
            float a2 = cp2.jN;

            // b = v_n - K * a
            float b1 = vn1 - (m.k11 * a1 + m.k12 * a2);
            float b2 = vn2 - (m.k12 * a1 + m.k22 * a2);

            float x1 = 0.0f;
            float x2 = 0.0f;

            // Quadrant 1: x = -K^-1 b >= 0
            float q1x = -(m.invK11 * b1 + m.invK12 * b2);
            float q1y = -(m.invK12 * b1 + m.invK22 * b2);
            if (q1x >= 0.0f && q1y >= 0.0f) {
                x1 = q1x;
                x2 = q1y;
                stats.quadCase1++;
            } else {
                // Quadrant 2: x1 = -b1/k11 >= 0, x2 = 0, K12*x1 + b2 >= 0
                float q2x = -b1 / m.k11;
                if (q2x >= 0.0f && (m.k12 * q2x + b2) >= 0.0f) {
                    x1 = q2x;
                    x2 = 0.0f;
                    stats.quadCase2++;
                } else {
                    // Quadrant 3: x1 = 0, x2 = -b2/k22 >= 0, K12*x2 + b1 >= 0
                    float q3y = -b2 / m.k22;
                    if (q3y >= 0.0f && (m.k12 * q3y + b1) >= 0.0f) {
                        x1 = 0.0f;
                        x2 = q3y;
                        stats.quadCase3++;
                    } else {
                        // Quadrant 4: x1 = 0, x2 = 0
                        x1 = 0.0f;
                        x2 = 0.0f;
                        stats.quadCase4++;
                    }
                }
            }

            float d1 = x1 - a1;
            float d2 = x2 - a2;
            cp1.jN = x1;
            cp2.jN = x2;
            stats.residualEnergy += (double)(d1 * d1 + d2 * d2);

            applyBodyImpulse(A, B, m.normal * d1, cp1.rA, cp1.rB);
            applyBodyImpulse(A, B, m.normal * d2, cp2.rA, cp2.rB);
        }
    }
}
