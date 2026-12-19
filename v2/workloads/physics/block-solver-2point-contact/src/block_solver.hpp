#pragma once

#include "math_simd.hpp"

struct Body {
    Vec4 pos;
    Vec4 vel;
    Vec4 angVel;
    Vec4 invInertia; // (invIx, invIy, invIz, 0)
    float invMass;
    float halfW;
    float halfH;
    float halfD;
};

struct ContactPoint {
    Vec4 rA;
    Vec4 rB;
    float separation;
    float normalMass;
    float tangentMass1;
    float tangentMass2;
    float velocityBias;
    float jN;
    float jT1;
    float jT2;
};

// 2-point simultaneous contact manifold along a shared resting edge/face
struct TwoPointManifold {
    int32_t bodyA;
    int32_t bodyB;
    int32_t pointCount; // 1 or 2
    bool blockValid;

    Vec4 normal;
    Vec4 tangent1;
    Vec4 tangent2;

    float friction;
    float restitution;

    ContactPoint pts[2];

    // 2x2 Delassus matrix K = J M^-1 J^T and its inverse K^-1
    float k11, k12, k22;
    float invK11, invK12, invK22;
};

struct SolverStats {
    uint64_t quadCase1; // both points active
    uint64_t quadCase2; // p1 active, p2 clamped
    uint64_t quadCase3; // p2 active, p1 clamped
    uint64_t quadCase4; // both separated
    uint64_t scalarFallbacks;
    double residualEnergy;
};

void precomputeBlockManifolds(Body* bodies, TwoPointManifold* manifolds, int32_t count, float dt);
void warmStartManifolds(Body* bodies, TwoPointManifold* manifolds, int32_t count);
void solveTwoPointContacts(Body* bodies, TwoPointManifold* manifolds, int32_t count, int32_t iters, SolverStats& stats);

uint64_t runBlockSolverScene();
