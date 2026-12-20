#include "block_solver.hpp"
#include "glorp_shim.h"

static inline uint32_t lcgNext(uint32_t& s) {
    s = s * 1664525u + 1013904223u;
    return s;
}

static inline float lcgFloat(uint32_t& s, float lo, float hi) {
    uint32_t r = lcgNext(s) >> 8;
    float t = static_cast<float>(r) * (1.0f / 16777216.0f);
    return lo + (hi - lo) * t;
}

static Vec4 normalize3(const Vec4& v) {
    float lenSq = dot3(v, v);
    if (lenSq > 1e-10f) {
        float inv = 1.0f / sqrtf(lenSq);
        return v * inv;
    }
    return Vec4(0.0f, 1.0f, 0.0f, 0.0f);
}

static void makeBasis(const Vec4& n, Vec4& t1, Vec4& t2) {
    Vec4 axis = (fabsf(n.x) < 0.7f) ? Vec4(1.0f, 0.0f, 0.0f) : Vec4(0.0f, 1.0f, 0.0f);
    t1 = normalize3(cross3(n, axis));
    t2 = normalize3(cross3(n, t1));
}

uint64_t runBlockSolverScene() {
    constexpr int32_t kNumBodies = 52;
    constexpr int32_t kNumStatic = 4;
    constexpr int32_t kNumManifolds = 96;
    constexpr int32_t kFrames = 24;
    constexpr int32_t kIters = 18;
    constexpr float dt = 1.0f / 60.0f;

    Body* bodies = static_cast<Body*>(glorp_calloc(kNumBodies, sizeof(Body)));
    TwoPointManifold* manifolds = static_cast<TwoPointManifold*>(glorp_calloc(kNumManifolds, sizeof(TwoPointManifold)));

    uint32_t rng = 0xB10C2026u;

    // 4 static ground / inclined ramp / ledge bodies
    for (int32_t i = 0; i < kNumStatic; i++) {
        bodies[i].pos = Vec4(static_cast<float>(i - 1) * 4.0f, -0.5f, 0.0f);
        bodies[i].invMass = 0.0f;
        bodies[i].invInertia = Vec4(0.0f, 0.0f, 0.0f, 0.0f);
        bodies[i].halfW = 4.0f;
        bodies[i].halfH = 0.5f;
        bodies[i].halfD = 2.0f;
    }

    // 48 dynamic wide boxes & cantilevered beams stacked in columns
    for (int32_t i = kNumStatic; i < kNumBodies; i++) {
        int32_t idx = i - kNumStatic;
        int32_t col = idx % 6;
        int32_t row = idx / 6;

        float mass = lcgFloat(rng, 1.5f, 18.0f);
        float w = lcgFloat(rng, 0.7f, 1.8f);
        float h = lcgFloat(rng, 0.22f, 0.55f);
        float d = lcgFloat(rng, 0.5f, 1.1f);

        bodies[i].pos = Vec4(
            (static_cast<float>(col) - 2.5f) * 2.4f + lcgFloat(rng, -0.15f, 0.15f),
            static_cast<float>(row) * 0.9f + 0.5f,
            lcgFloat(rng, -0.3f, 0.3f)
        );
        bodies[i].vel = Vec4(lcgFloat(rng, -0.3f, 0.3f), lcgFloat(rng, -0.8f, 0.05f), lcgFloat(rng, -0.2f, 0.2f));
        bodies[i].angVel = Vec4(lcgFloat(rng, -0.6f, 0.6f), lcgFloat(rng, -0.3f, 0.3f), lcgFloat(rng, -0.8f, 0.8f));
        bodies[i].invMass = 1.0f / mass;

        // Box principal inertia inverse: 12 / (m * (a^2 + b^2))
        float wx2 = 4.0f * w * w;
        float hy2 = 4.0f * h * h;
        float dz2 = 4.0f * d * d;
        bodies[i].invInertia = Vec4(
            12.0f / (mass * (hy2 + dz2)),
            12.0f / (mass * (wx2 + dz2)),
            12.0f / (mass * (wx2 + hy2)),
            0.0f
        );
        bodies[i].halfW = w;
        bodies[i].halfH = h;
        bodies[i].halfD = d;
    }

    // Build 96 resting-edge 2-point contact manifolds (vertical stacks + cross-bridges)
    for (int32_t m = 0; m < kNumManifolds; m++) {
        TwoPointManifold& mf = manifolds[m];
        if (m < 48) {
            // Vertical stack contact: row r resting on row r-1 (or static ground)
            int32_t col = m % 6;
            int32_t row = m / 6;
            int32_t upper = kNumStatic + m;
            int32_t lower = (row == 0) ? (col % kNumStatic) : (kNumStatic + (row - 1) * 6 + col);
            mf.bodyA = lower;
            mf.bodyB = upper;
            mf.pointCount = 2;

            float tilt = (row == 0 && (col & 1)) ? 0.14f : lcgFloat(rng, -0.06f, 0.06f);
            mf.normal = normalize3(Vec4(tilt, 1.0f, lcgFloat(rng, -0.04f, 0.04f)));
        } else {
            // Cross-beam / cantilevered bridge contacts (more asymmetric lever arms -> exercises Q2/Q3)
            int32_t idx = m - 48;
            int32_t a = kNumStatic + (idx % 48);
            int32_t b = kNumStatic + ((idx + 1 + (idx / 12)) % 48);
            if (a == b) b = kNumStatic + ((a + 7) % 48);
            mf.bodyA = a;
            mf.bodyB = b;
            mf.pointCount = (idx % 9 == 0) ? 1 : 2;
            mf.normal = normalize3(Vec4(lcgFloat(rng, -0.35f, 0.35f), 0.92f, lcgFloat(rng, -0.25f, 0.25f)));
        }

        makeBasis(mf.normal, mf.tangent1, mf.tangent2);
        mf.friction = lcgFloat(rng, 0.35f, 0.75f);
        mf.restitution = (m % 7 == 0) ? 0.15f : 0.0f;

        const Body& A = bodies[mf.bodyA];
        const Body& B = bodies[mf.bodyB];
        float span = (A.halfW < B.halfW ? A.halfW : B.halfW) * 0.85f;
        float offZ = lcgFloat(rng, -0.2f, 0.2f);

        mf.pts[0].rA = Vec4(-span, A.halfH, offZ);
        mf.pts[0].rB = Vec4(-span, -B.halfH, offZ);
        mf.pts[0].separation = lcgFloat(rng, -0.025f, 0.004f);

        mf.pts[1].rA = Vec4(span, A.halfH, -offZ);
        mf.pts[1].rB = Vec4(span, -B.halfH, -offZ);
        mf.pts[1].separation = lcgFloat(rng, -0.025f, 0.008f);
    }

    SolverStats stats{};

    for (int32_t frame = 0; frame < kFrames; frame++) {
        // Apply gravity & slight lateral disturbance to test teetering resistance
        float windX = (frame % 8 == 3) ? 0.35f : 0.0f;
        for (int32_t i = kNumStatic; i < kNumBodies; i++) {
            bodies[i].vel.x += windX * dt;
            bodies[i].vel.y -= 9.81f * dt;
        }

        precomputeBlockManifolds(bodies, manifolds, kNumManifolds, dt);
        warmStartManifolds(bodies, manifolds, kNumManifolds);
        solveTwoPointContacts(bodies, manifolds, kNumManifolds, kIters, stats);

        // Integrate positions & update separations slightly
        for (int32_t i = kNumStatic; i < kNumBodies; i++) {
            bodies[i].pos = bodies[i].pos + bodies[i].vel * dt;
            bodies[i].vel = bodies[i].vel * 0.996f;
            bodies[i].angVel = bodies[i].angVel * 0.992f;
        }

        for (int32_t m = 0; m < kNumManifolds; m++) {
            TwoPointManifold& mf = manifolds[m];
            const Body& A = bodies[mf.bodyA];
            const Body& B = bodies[mf.bodyB];
            for (int32_t p = 0; p < mf.pointCount; p++) {
                Vec4 worldA = A.pos + mf.pts[p].rA;
                Vec4 worldB = B.pos + mf.pts[p].rB;
                mf.pts[p].separation = dot3(worldB - worldA, mf.normal) - 0.008f;
            }
        }
    }

    uint64_t h = glorp_fnv1a64_init();
    for (int32_t i = 0; i < kNumBodies; i++) {
        h = glorp_fnv1a64_u64(h, f32Bits(bodies[i].pos.x));
        h = glorp_fnv1a64_u64(h, f32Bits(bodies[i].pos.y));
        h = glorp_fnv1a64_u64(h, f32Bits(bodies[i].vel.y));
        h = glorp_fnv1a64_u64(h, f32Bits(bodies[i].angVel.z));
    }
    for (int32_t m = 0; m < kNumManifolds; m++) {
        h = glorp_fnv1a64_u64(h, f32Bits(manifolds[m].pts[0].jN));
        h = glorp_fnv1a64_u64(h, f32Bits(manifolds[m].pts[1].jN));
        h = glorp_fnv1a64_u64(h, f32Bits(manifolds[m].pts[0].jT1));
    }
    h = glorp_fnv1a64_u64(h, stats.quadCase1);
    h = glorp_fnv1a64_u64(h, stats.quadCase2);
    h = glorp_fnv1a64_u64(h, stats.quadCase3);
    h = glorp_fnv1a64_u64(h, stats.quadCase4);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stats.residualEnergy * 1000.0));

    glorp_free(manifolds);
    glorp_free(bodies);
    return h;
}
