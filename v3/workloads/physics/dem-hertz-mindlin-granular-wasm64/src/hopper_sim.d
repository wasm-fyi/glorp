module hopper_sim;

import core.simd;
import vec3;
import spatial_hash;
import tangential_map;
import hertz_mindlin;

@nogc nothrow:

struct GranularWorld {
    align(16) float4[MAX_GRAINS] pos;
    align(16) float4[MAX_GRAINS] vel;
    align(16) float4[MAX_GRAINS] omega;
    align(16) float4[MAX_GRAINS] force;
    align(16) float4[MAX_GRAINS] torque;

    float[MAX_GRAINS] radius;
    float[MAX_GRAINS] mass;
    float[MAX_GRAINS] invMass;
    float[MAX_GRAINS] invInertia;
    ubyte[MAX_GRAINS] material;

    SpatialHashGrid grid;
    TangentialMap tmap;

    size_t count;
    float maxRadius;
    uint stepIndex;
    double totalNormalImpulse;
}

__gshared GranularWorld gWorld = void;

void resetWorld(GranularWorld* w, size_t nGrains) {
    w.count = nGrains;
    w.maxRadius = 0.0f;
    w.stepIndex = 0;
    w.totalNormalImpulse = 0.0;
    clearMap(&w.tmap);
    for (size_t i = 0; i < MAX_GRAINS; ++i) {
        w.pos[i] = make4(0.0f, 0.0f, 0.0f);
        w.vel[i] = make4(0.0f, 0.0f, 0.0f);
        w.omega[i] = make4(0.0f, 0.0f, 0.0f);
        w.force[i] = make4(0.0f, 0.0f, 0.0f);
        w.torque[i] = make4(0.0f, 0.0f, 0.0f);
        w.radius[i] = 0.02f;
        w.mass[i] = 0.001f;
        w.invMass[i] = 1000.0f;
        w.invInertia[i] = 1000.0f;
        w.material[i] = 0;
    }
}

void initGrain(GranularWorld* w, size_t idx, float4 p, float4 v, float r, ubyte mat) {
    w.pos[idx] = p;
    w.vel[idx] = v;
    w.omega[idx] = make4(0.0f, 0.0f, 0.0f);
    w.radius[idx] = r;
    w.material[idx] = mat;

    enum float PI = 3.141592653589793f;
    float vol = (4.0f / 3.0f) * PI * r * r * r;
    float m = vol * gMaterials[mat].density;
    float inertia = 0.4f * m * r * r;
    w.mass[idx] = m;
    w.invMass[idx] = 1.0f / m;
    w.invInertia[idx] = 1.0f / inertia;
    if (r > w.maxRadius) w.maxRadius = r;
}

pragma(inline, true)
float nextRandF(ref uint rng) {
    rng = rng * 1664525U + 1013904223U;
    return cast(float)(rng >> 8) / 16777216.0f;
}

void populateHopperScene(GranularWorld* w) {
    enum size_t N = 560;
    resetWorld(w, N);

    // Deterministic LCG for polydisperse sand, gravel, and pharma pellets
    uint rng = 0x2468ACE1U;

    size_t idx = 0;
    // Pack grains inside conical hopper above y = 0.36 m (10 layers x 56 grains)
    for (int layer = 0; layer < 10 && idx < N; ++layer) {
        float y = 0.34f + cast(float) layer * 0.072f;
        // Conical hopper envelope radius at y: strictly inside wall (0.165 + (y-0.32)*0.38)
        float coneR = 0.165f + (y - 0.32f) * 0.38f;
        for (int ring = 0; ring < 56 && idx < N; ++ring) {
            float angle = cast(float) ring * 2.3999632f + cast(float) layer * 0.41f;
            float frac = sqrtf32(cast(float)(ring + 1) / 57.0f);
            float radPos = frac * (coneR - 0.042f);
            float x = radPos * cosApprox(angle);
            float z = radPos * sinApprox(angle);

            ubyte mat = cast(ubyte)(idx % 3);
            float baseR = (mat == 0) ? 0.020f : ((mat == 1) ? 0.026f : 0.022f);
            float r = baseR * (0.88f + 0.20f * nextRandF(rng));

            float vx = (nextRandF(rng) - 0.5f) * 0.08f;
            float vy = -1.65f - 0.25f * nextRandF(rng);
            float vz = (nextRandF(rng) - 0.5f) * 0.08f;

            initGrain(w, idx, make4(x, y, z), make4(vx, vy, vz), r, mat);
            idx++;
        }
    }
}

pragma(inline, true)
float sinApprox(float xIn) {
    enum float PI = 3.141592653589793f;
    enum float TWO_PI = 6.283185307179586f;
    float x = xIn;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    if (x > PI * 0.5f) x = PI - x;
    else if (x < -PI * 0.5f) x = -PI - x;
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.008333333f + x2 * (-0.0001984127f + x2 * 0.000002755732f))));
}

pragma(inline, true)
float cosApprox(float xIn) {
    return sinApprox(xIn + 1.5707963267948966f);
}

void computeForces(GranularWorld* w, float dt, bool includeGravity, bool includeWalls) {
    const size_t n = w.count;
    const float4 grav = make4(0.0f, includeGravity ? -9.81f : 0.0f, 0.0f);

    for (size_t i = 0; i < n; ++i) {
        w.force[i] = grav * splat4(w.mass[i]);
        w.torque[i] = make4(0.0f, 0.0f, 0.0f);
    }

    rebuildGrid(&w.grid, w.pos.ptr, n, w.maxRadius * 2.15f);

    // 1. Grain-grain contacts via 3x3x3 spatial hash neighborhood
    for (size_t i = 0; i < n; ++i) {
        int cx = cast(int) w.grid.cellX[i];
        int cy = cast(int) w.grid.cellY[i];
        int cz = cast(int) w.grid.cellZ[i];

        float4 pA = w.pos[i];
        float4 vA = w.vel[i];
        float4 wA = w.omega[i];
        float rA = w.radius[i];
        float mA = w.mass[i];
        ubyte matA = w.material[i];

        for (size_t k = 0; k < 27; ++k) {
            int nx = cx + cast(int) DX[k];
            int ny = cy + cast(int) DY[k];
            int nz = cz + cast(int) DZ[k];
            uint bucket = hashCell(nx, ny, nz);

            int j = w.grid.cellHead[bucket];
            while (j >= 0) {
                if (cast(size_t) j > i) {
                    // Verify exact cell match to ignore hash collisions
                    if (cast(int) w.grid.cellX[j] == nx &&
                        cast(int) w.grid.cellY[j] == ny &&
                        cast(int) w.grid.cellZ[j] == nz) {
                        ulong key = makePairKey(cast(uint) i, cast(uint) j);
                        float fn = resolveHertzMindlinPair(
                            i, key, w.stepIndex, dt,
                            pA, vA, wA, rA, mA, matA,
                            w.pos[j], w.vel[j], w.omega[j], w.radius[j], w.mass[j], w.material[j],
                            false, make4(0.0f, 1.0f, 0.0f), 0.0f,
                            w.force[i], w.torque[i],
                            w.force[j], w.torque[j],
                            &w.tmap
                        );
                        w.totalNormalImpulse += cast(double) fn * cast(double) dt;
                    }
                }
                j = w.grid.nextGrain[j];
            }
        }
    }

    if (!includeWalls) return;

    // 2. Hopper cone, floor, and side containment walls
    // Cone wall: y in [0.32, 1.50], R_cone(y) = 0.165 + (y - 0.32) * 0.38
    enum float CONE_SLOPE = 0.38f;
    enum float CONE_INV_NORM = 0.934818f; // 1 / sqrt(1 + 0.38^2)
    float4 dummyF = make4(0, 0, 0);
    float4 dummyT = make4(0, 0, 0);

    for (size_t i = 0; i < n; ++i) {
        float4 p = w.pos[i];
        float r = w.radius[i];
        float4 v = w.vel[i];
        float4 om = w.omega[i];
        float m = w.mass[i];
        ubyte mat = w.material[i];

        // Floor plane y = 0.0
        if (p[1] - r < 0.0f) {
            float pen = r - p[1];
            ulong wkey = makePairKey(cast(uint) i, 0x80000001U);
            float fn = resolveHertzMindlinPair(
                i, wkey, w.stepIndex, dt,
                p, v, om, r, m, mat,
                p, v, om, r, m, 1,
                true, make4(0.0f, 1.0f, 0.0f), pen,
                w.force[i], w.torque[i], dummyF, dummyT, &w.tmap
            );
            w.totalNormalImpulse += cast(double) fn * cast(double) dt;
        }

        // Conical hopper wall for y >= 0.30
        if (p[1] >= 0.30f && p[1] <= 1.60f) {
            float rhoSq = p[0] * p[0] + p[2] * p[2];
            if (rhoSq > 1e-10f) {
                float rho = sqrtf32(rhoSq);
                float coneR = 0.165f + (p[1] - 0.32f) * CONE_SLOPE;
                // Perpendicular distance from grain center to slanted cone wall: (coneR - rho) * cos(alpha)
                float signedDist = (coneR - rho) * CONE_INV_NORM;
                if (signedDist < r) {
                    float pen = r - signedDist;
                    float invRho = 1.0f / rho;
                    // Inward normal: (-cos(alpha)*x/rho, +sin(alpha), -cos(alpha)*z/rho)
                    float4 wn = make4(
                        -CONE_INV_NORM * p[0] * invRho,
                        CONE_SLOPE * CONE_INV_NORM,
                        -CONE_INV_NORM * p[2] * invRho
                    );
                    ulong wkey = makePairKey(cast(uint) i, 0x80000002U);
                    float fn = resolveHertzMindlinPair(
                        i, wkey, w.stepIndex, dt,
                        p, v, om, r, m, mat,
                        p, v, om, r, m, 1,
                        true, wn, pen,
                        w.force[i], w.torque[i], dummyF, dummyT, &w.tmap
                    );
                    w.totalNormalImpulse += cast(double) fn * cast(double) dt;
                }
            }
        }

        // Lower collecting bin radial cylinder wall (r_bin = 0.48 m for y < 0.35 m)
        if (p[1] < 0.35f) {
            float rhoSq = p[0] * p[0] + p[2] * p[2];
            if (rhoSq > 1e-10f) {
                float rho = sqrtf32(rhoSq);
                enum float BIN_R = 0.48f;
                if (rho + r > BIN_R) {
                    float pen = (rho + r) - BIN_R;
                    float invRho = 1.0f / rho;
                    float4 wn = make4(-p[0] * invRho, 0.0f, -p[2] * invRho);
                    ulong wkey = makePairKey(cast(uint) i, 0x80000003U);
                    float fn = resolveHertzMindlinPair(
                        i, wkey, w.stepIndex, dt,
                        p, v, om, r, m, mat,
                        p, v, om, r, m, 1,
                        true, wn, pen,
                        w.force[i], w.torque[i], dummyF, dummyT, &w.tmap
                    );
                    w.totalNormalImpulse += cast(double) fn * cast(double) dt;
                }
            }
        }
    }
}

void stepVerlet(GranularWorld* w, float dt, bool includeGravity, bool includeWalls) {
    w.stepIndex++;
    const size_t n = w.count;
    const float4 halfDt = splat4(0.5f * dt);
    const float4 dtVec = splat4(dt);

    // Half-kick velocity + full position drift
    for (size_t i = 0; i < n; ++i) {
        float4 im = splat4(w.invMass[i]);
        float4 ii = splat4(w.invInertia[i]);
        w.vel[i] += w.force[i] * im * halfDt;
        w.omega[i] += w.torque[i] * ii * halfDt;
        w.pos[i] += w.vel[i] * dtVec;
    }

    // Recompute Hertz-Mindlin contact forces
    computeForces(w, dt, includeGravity, includeWalls);

    // Second half-kick
    for (size_t i = 0; i < n; ++i) {
        float4 im = splat4(w.invMass[i]);
        float4 ii = splat4(w.invInertia[i]);
        w.vel[i] += w.force[i] * im * halfDt;
        w.omega[i] += w.torque[i] * ii * halfDt;
    }
}

float totalKineticEnergy(const(GranularWorld)* w) {
    double ke = 0.0;
    for (size_t i = 0; i < w.count; ++i) {
        float v2 = lenSq3(w.vel[i]);
        float w2 = lenSq3(w.omega[i]);
        float inertia = 0.4f * w.mass[i] * w.radius[i] * w.radius[i];
        ke += 0.5 * cast(double) w.mass[i] * cast(double) v2 +
              0.5 * cast(double) inertia * cast(double) w2;
    }
    return cast(float) ke;
}
