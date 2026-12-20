module solver;

import core.simd;
import math_simd;
import cone_proj;

@nogc nothrow:

enum int N_BODIES = 64;
enum int N_CONTACTS = 256;
enum int N_FRAMES = 14;
enum int N_ITERS = 20;

struct BodySoA {
    float[N_BODIES] vx, vy, vz;
    float[N_BODIES] wx, wy, wz;
    float[N_BODIES] invMass;
    float[N_BODIES] invIx, invIy, invIz;
}

struct ContactSoA {
    int[N_CONTACTS] bodyA;
    int[N_CONTACTS] bodyB;

    // Contact frame (normal n, anisotropic tangents u, v)
    float[N_CONTACTS] nx, ny, nz;
    float[N_CONTACTS] ux, uy, uz;
    float[N_CONTACTS] vx, vy, vz;

    // Lever arms rA, rB
    float[N_CONTACTS] rax, ray, raz;
    float[N_CONTACTS] rbx, rby, rbz;

    // Preconditioned Delassus diagonal & off-diagonal couplings
    float[N_CONTACTS] invKnn, invKuu, invKvv;
    float[N_CONTACTS] kNU, kNV, kUV;

    // Anisotropic friction parameters and normal bias
    float[N_CONTACTS] muU, muV;
    float[N_CONTACTS] rhsN;

    // Warm-started & solved impulses
    float[N_CONTACTS] lamN, lamU, lamV;
}

private __gshared BodySoA gBodies;
private __gshared ContactSoA gContacts;

private uint lcgNext(ref uint s) {
    s = s * 1664525u + 1013904223u;
    return s;
}

private float lcgFloat(ref uint s, float lo, float hi) {
    uint r = lcgNext(s) >> 8;
    float t = cast(float)r * (1.0f / 16777216.0f);
    return lo + (hi - lo) * t;
}

private void normalize3(ref float x, ref float y, ref float z) {
    float len = scalarSqrt(x * x + y * y + z * z);
    if (len > 1e-8f) {
        float inv = 1.0f / len;
        x *= inv; y *= inv; z *= inv;
    } else {
        x = 0.0f; y = 1.0f; z = 0.0f;
    }
}

private void cross3(
    float ax, float ay, float az,
    float bx, float by, float bz,
    out float cx, out float cy, out float cz
) {
    cx = ay * bz - az * by;
    cy = az * bx - ax * bz;
    cz = ax * by - ay * bx;
}

private float rowEffMass(
    int a, int b,
    float dx, float dy, float dz,
    float rax, float ray, float raz,
    float rbx, float rby, float rbz
) {
    float cxA, cyA, czA;
    cross3(rax, ray, raz, dx, dy, dz, cxA, cyA, czA);
    float cxB, cyB, czB;
    cross3(rbx, rby, rbz, dx, dy, dz, cxB, cyB, czB);

    float k = gBodies.invMass[a] + gBodies.invMass[b]
        + cxA * cxA * gBodies.invIx[a] + cyA * cyA * gBodies.invIy[a] + czA * czA * gBodies.invIz[a]
        + cxB * cxB * gBodies.invIx[b] + cyB * cyB * gBodies.invIy[b] + czB * czB * gBodies.invIz[b];
    return k;
}

private float rowCrossMass(
    int a, int b,
    float d1x, float d1y, float d1z,
    float d2x, float d2y, float d2z,
    float rax, float ray, float raz,
    float rbx, float rby, float rbz
) {
    float c1ax, c1ay, c1az, c2ax, c2ay, c2az;
    cross3(rax, ray, raz, d1x, d1y, d1z, c1ax, c1ay, c1az);
    cross3(rax, ray, raz, d2x, d2y, d2z, c2ax, c2ay, c2az);

    float c1bx, c1by, c1bz, c2bx, c2by, c2bz;
    cross3(rbx, rby, rbz, d1x, d1y, d1z, c1bx, c1by, c1bz);
    cross3(rbx, rby, rbz, d2x, d2y, d2z, c2bx, c2by, c2bz);

    return (d1x * d2x + d1y * d2y + d1z * d2z) * (gBodies.invMass[a] + gBodies.invMass[b])
        + c1ax * c2ax * gBodies.invIx[a] + c1ay * c2ay * gBodies.invIy[a] + c1az * c2az * gBodies.invIz[a]
        + c1bx * c2bx * gBodies.invIx[b] + c1by * c2by * gBodies.invIy[b] + c1bz * c2bz * gBodies.invIz[b];
}

void initScene() {
    uint rng = 0x51A7F3C9u;

    for (int i = 0; i < N_BODIES; i++) {
        float m = lcgFloat(rng, 0.8f, 12.0f);
        gBodies.invMass[i] = (i < 4) ? 0.0f : (1.0f / m); // 4 static ground/wall bodies
        float invI = (i < 4) ? 0.0f : (1.0f / (m * 0.35f));
        gBodies.invIx[i] = invI * lcgFloat(rng, 0.7f, 1.3f);
        gBodies.invIy[i] = invI * lcgFloat(rng, 0.7f, 1.3f);
        gBodies.invIz[i] = invI * lcgFloat(rng, 0.7f, 1.3f);

        gBodies.vx[i] = (i < 4) ? 0.0f : lcgFloat(rng, -2.5f, 2.5f);
        gBodies.vy[i] = (i < 4) ? 0.0f : lcgFloat(rng, -3.5f, 1.2f);
        gBodies.vz[i] = (i < 4) ? 0.0f : lcgFloat(rng, -2.5f, 2.5f);

        gBodies.wx[i] = (i < 4) ? 0.0f : lcgFloat(rng, -3.0f, 3.0f);
        gBodies.wy[i] = (i < 4) ? 0.0f : lcgFloat(rng, -3.0f, 3.0f);
        gBodies.wz[i] = (i < 4) ? 0.0f : lcgFloat(rng, -3.0f, 3.0f);
    }

    for (int c = 0; c < N_CONTACTS; c++) {
        int a = c % N_BODIES;
        int b = (c * 7 + 5) % N_BODIES;
        if (a == b) b = (a + 1) % N_BODIES;
        if (a < 4 && b < 4) b = 4 + (c % (N_BODIES - 4));

        gContacts.bodyA[c] = a;
        gContacts.bodyB[c] = b;

        float nx = lcgFloat(rng, -0.45f, 0.45f);
        float ny = lcgFloat(rng, 0.65f, 1.0f);
        float nz = lcgFloat(rng, -0.45f, 0.45f);
        normalize3(nx, ny, nz);

        // Anisotropic grain tangent u
        float ux = lcgFloat(rng, -1.0f, 1.0f);
        float uy = lcgFloat(rng, -0.5f, 0.5f);
        float uz = lcgFloat(rng, -1.0f, 1.0f);
        float dotNU = nx * ux + ny * uy + nz * uz;
        ux -= dotNU * nx;
        uy -= dotNU * ny;
        uz -= dotNU * nz;
        normalize3(ux, uy, uz);

        float vx, vy, vz;
        cross3(nx, ny, nz, ux, uy, uz, vx, vy, vz);
        normalize3(vx, vy, vz);

        gContacts.nx[c] = nx; gContacts.ny[c] = ny; gContacts.nz[c] = nz;
        gContacts.ux[c] = ux; gContacts.uy[c] = uy; gContacts.uz[c] = uz;
        gContacts.vx[c] = vx; gContacts.vy[c] = vy; gContacts.vz[c] = vz;

        float rax = lcgFloat(rng, -0.6f, 0.6f);
        float ray = lcgFloat(rng, -0.6f, 0.6f);
        float raz = lcgFloat(rng, -0.6f, 0.6f);
        float rbx = lcgFloat(rng, -0.6f, 0.6f);
        float rby = lcgFloat(rng, -0.6f, 0.6f);
        float rbz = lcgFloat(rng, -0.6f, 0.6f);

        gContacts.rax[c] = rax; gContacts.ray[c] = ray; gContacts.raz[c] = raz;
        gContacts.rbx[c] = rbx; gContacts.rby[c] = rby; gContacts.rbz[c] = rbz;

        float knn = rowEffMass(a, b, nx, ny, nz, rax, ray, raz, rbx, rby, rbz);
        float kuu = rowEffMass(a, b, ux, uy, uz, rax, ray, raz, rbx, rby, rbz);
        float kvv = rowEffMass(a, b, vx, vy, vz, rax, ray, raz, rbx, rby, rbz);

        // Regularization / compliance for numerical stability
        float reg = 1e-4f;
        gContacts.invKnn[c] = 1.0f / (knn + reg);
        gContacts.invKuu[c] = 1.0f / (kuu + reg);
        gContacts.invKvv[c] = 1.0f / (kvv + reg);

        gContacts.kNU[c] = rowCrossMass(a, b, nx, ny, nz, ux, uy, uz, rax, ray, raz, rbx, rby, rbz);
        gContacts.kNV[c] = rowCrossMass(a, b, nx, ny, nz, vx, vy, vz, rax, ray, raz, rbx, rby, rbz);
        gContacts.kUV[c] = rowCrossMass(a, b, ux, uy, uz, vx, vy, vz, rax, ray, raz, rbx, rby, rbz);

        // Strong anisotropic friction (e.g. skates / milled steel / tire tread)
        gContacts.muU[c] = lcgFloat(rng, 0.12f, 0.35f);
        gContacts.muV[c] = lcgFloat(rng, 0.65f, 1.25f);
        gContacts.rhsN[c] = lcgFloat(rng, -0.18f, 0.04f);

        gContacts.lamN[c] = 0.0f;
        gContacts.lamU[c] = 0.0f;
        gContacts.lamV[c] = 0.0f;
    }
}

private void applyImpulse(int a, int b, float ix, float iy, float iz,
                          float rax, float ray, float raz,
                          float rbx, float rby, float rbz) {
    float ima = gBodies.invMass[a];
    float imb = gBodies.invMass[b];

    gBodies.vx[a] -= ix * ima;
    gBodies.vy[a] -= iy * ima;
    gBodies.vz[a] -= iz * ima;
    gBodies.vx[b] += ix * imb;
    gBodies.vy[b] += iy * imb;
    gBodies.vz[b] += iz * imb;

    float tax, tay, taz, tbx, tby, tbz;
    cross3(rax, ray, raz, ix, iy, iz, tax, tay, taz);
    cross3(rbx, rby, rbz, ix, iy, iz, tbx, tby, tbz);

    gBodies.wx[a] -= tax * gBodies.invIx[a];
    gBodies.wy[a] -= tay * gBodies.invIy[a];
    gBodies.wz[a] -= taz * gBodies.invIz[a];
    gBodies.wx[b] += tbx * gBodies.invIx[b];
    gBodies.wy[b] += tby * gBodies.invIy[b];
    gBodies.wz[b] += tbz * gBodies.invIz[b];
}

private void computeRelativeVel(
    int c,
    out float relN,
    out float relU,
    out float relV
) {
    int a = gContacts.bodyA[c];
    int b = gContacts.bodyB[c];

    float wax, way, waz, wbx, wby, wbz;
    cross3(gBodies.wx[a], gBodies.wy[a], gBodies.wz[a],
           gContacts.rax[c], gContacts.ray[c], gContacts.raz[c],
           wax, way, waz);
    cross3(gBodies.wx[b], gBodies.wy[b], gBodies.wz[b],
           gContacts.rbx[c], gContacts.rby[c], gContacts.rbz[c],
           wbx, wby, wbz);

    float dvx = (gBodies.vx[b] + wbx) - (gBodies.vx[a] + wax);
    float dvy = (gBodies.vy[b] + wby) - (gBodies.vy[a] + way);
    float dvz = (gBodies.vz[b] + wbz) - (gBodies.vz[a] + waz);

    relN = dvx * gContacts.nx[c] + dvy * gContacts.ny[c] + dvz * gContacts.nz[c];
    relU = dvx * gContacts.ux[c] + dvy * gContacts.uy[c] + dvz * gContacts.uz[c];
    relV = dvx * gContacts.vx[c] + dvy * gContacts.vy[c] + dvz * gContacts.vz[c];
}

ulong runConeSolverBenchmark() {
    initScene();

    float[4] batchRelU;
    float[4] batchRelV;
    float[4] batchOldN;
    float[4] batchOldU;
    float[4] batchOldV;

    double residualAcc = 0.0;

    for (int frame = 0; frame < N_FRAMES; frame++) {
        // Gravity step on dynamic bodies
        for (int b = 4; b < N_BODIES; b++) {
            gBodies.vy[b] -= 9.81f * (1.0f / 60.0f);
        }

        // Warm-start cached impulses from previous frame
        for (int c = 0; c < N_CONTACTS; c++) {
            float ln = gContacts.lamN[c] * 0.85f;
            float lu = gContacts.lamU[c] * 0.85f;
            float lv = gContacts.lamV[c] * 0.85f;
            gContacts.lamN[c] = ln;
            gContacts.lamU[c] = lu;
            gContacts.lamV[c] = lv;

            float ix = ln * gContacts.nx[c] + lu * gContacts.ux[c] + lv * gContacts.vx[c];
            float iy = ln * gContacts.ny[c] + lu * gContacts.uy[c] + lv * gContacts.vy[c];
            float iz = ln * gContacts.nz[c] + lu * gContacts.uz[c] + lv * gContacts.vz[c];
            applyImpulse(
                gContacts.bodyA[c], gContacts.bodyB[c],
                ix, iy, iz,
                gContacts.rax[c], gContacts.ray[c], gContacts.raz[c],
                gContacts.rbx[c], gContacts.rby[c], gContacts.rbz[c]
            );
        }

        // Preconditioned PGS + SIMD4 dual-cone projection loop
        for (int iter = 0; iter < N_ITERS; iter++) {
            for (int base = 0; base < N_CONTACTS; base += 4) {
                // Save previous impulses & compute unconstrained preconditioned trial impulses
                for (int k = 0; k < 4; k++) {
                    int c = base + k;
                    float rn, ru, rv;
                    computeRelativeVel(c, rn, ru, rv);
                    batchRelU[k] = ru;
                    batchRelV[k] = rv;

                    float oldN = gContacts.lamN[c];
                    float oldU = gContacts.lamU[c];
                    float oldV = gContacts.lamV[c];
                    batchOldN[k] = oldN;
                    batchOldU[k] = oldU;
                    batchOldV[k] = oldV;

                    // Preconditioned normal & tangent Gauss-Seidel update with off-diagonal coupling
                    float dN = -(rn + gContacts.rhsN[c] + 0.08f * (gContacts.kNU[c] * oldU + gContacts.kNV[c] * oldV)) * gContacts.invKnn[c];
                    float dU = -(ru + 0.08f * (gContacts.kNU[c] * oldN + gContacts.kUV[c] * oldV)) * gContacts.invKuu[c];
                    float dV = -(rv + 0.08f * (gContacts.kNV[c] * oldN + gContacts.kUV[c] * oldU)) * gContacts.invKvv[c];

                    gContacts.lamN[c] = oldN + dN;
                    gContacts.lamU[c] = oldU + dU;
                    gContacts.lamV[c] = oldV + dV;
                }

                // 4-lane SIMD anisotropic ellipsoidal cone projection
                float4 vLamN = load4(&gContacts.lamN[base]);
                float4 vLamU = load4(&gContacts.lamU[base]);
                float4 vLamV = load4(&gContacts.lamV[base]);
                float4 vMuU  = load4(&gContacts.muU[base]);
                float4 vMuV  = load4(&gContacts.muV[base]);
                float4 vInvN = load4(&gContacts.invKnn[base]);
                float4 vInvU = load4(&gContacts.invKuu[base]);
                float4 vInvV = load4(&gContacts.invKvv[base]);
                float4 vRelU = load4(batchRelU.ptr);
                float4 vRelV = load4(batchRelV.ptr);

                projectAnisotropicCone4(
                    &vLamN, &vLamU, &vLamV,
                    vMuU, vMuV,
                    vInvN, vInvU, vInvV,
                    vRelU, vRelV
                );

                store4(&gContacts.lamN[base], vLamN);
                store4(&gContacts.lamU[base], vLamU);
                store4(&gContacts.lamV[base], vLamV);

                // Apply impulse delta back to bodies
                for (int k = 0; k < 4; k++) {
                    int c = base + k;
                    float dN = gContacts.lamN[c] - batchOldN[k];
                    float dU = gContacts.lamU[c] - batchOldU[k];
                    float dV = gContacts.lamV[c] - batchOldV[k];

                    residualAcc += cast(double)(dN * dN + dU * dU + dV * dV);

                    float ix = dN * gContacts.nx[c] + dU * gContacts.ux[c] + dV * gContacts.vx[c];
                    float iy = dN * gContacts.ny[c] + dU * gContacts.uy[c] + dV * gContacts.vy[c];
                    float iz = dN * gContacts.nz[c] + dU * gContacts.uz[c] + dV * gContacts.vz[c];

                    applyImpulse(
                        gContacts.bodyA[c], gContacts.bodyB[c],
                        ix, iy, iz,
                        gContacts.rax[c], gContacts.ray[c], gContacts.raz[c],
                        gContacts.rbx[c], gContacts.rby[c], gContacts.rbz[c]
                    );
                }
            }
        }

        // Mild aerodynamic damping between frames
        for (int b = 4; b < N_BODIES; b++) {
            gBodies.vx[b] *= 0.995f;
            gBodies.vy[b] *= 0.995f;
            gBodies.vz[b] *= 0.995f;
            gBodies.wx[b] *= 0.99f;
            gBodies.wy[b] *= 0.99f;
            gBodies.wz[b] *= 0.99f;
        }
    }

    // FNV-1a 64-bit checksum of final impulses, velocities, and dual residual
    ulong h = 14695981039346656037UL;
    enum ulong FNV_PRIME = 1099511628211UL;

    for (int c = 0; c < N_CONTACTS; c++) {
        uint bitsN = f32Bits(gContacts.lamN[c]);
        uint bitsU = f32Bits(gContacts.lamU[c]);
        uint bitsV = f32Bits(gContacts.lamV[c]);
        h = (h ^ bitsN) * FNV_PRIME;
        h = (h ^ bitsU) * FNV_PRIME;
        h = (h ^ bitsV) * FNV_PRIME;
    }
    for (int b = 0; b < N_BODIES; b++) {
        h = (h ^ f32Bits(gBodies.vx[b])) * FNV_PRIME;
        h = (h ^ f32Bits(gBodies.vy[b])) * FNV_PRIME;
        h = (h ^ f32Bits(gBodies.wz[b])) * FNV_PRIME;
    }
    uint resQuant = cast(uint)(residualAcc * 100.0);
    h = (h ^ resQuant) * FNV_PRIME;

    return h;
}
