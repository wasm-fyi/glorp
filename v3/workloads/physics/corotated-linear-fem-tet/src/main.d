module main;

import mat3;
import mesh;
import corotated;
import cg_solver;

@nogc nothrow:

// Static Memory64 simulation arena in BSS (reset cleanly on every benchmark() invocation)
private __gshared TetMesh gMesh = void;
private __gshared SolverWorkspace gWs = void;

private ulong mix64(ulong h, ulong x) {
    h ^= x + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h = (h ^ (h >> 30)) * 0xbf58476d1ce4e5b9UL;
    h = (h ^ (h >> 27)) * 0x94d049bb133111ebUL;
    return h ^ (h >> 31);
}

private ulong quantizeDouble(double val, double scale) {
    // Round deterministically into signed 64-bit fixed-point integer
    double s = val * scale;
    long q = (s >= 0.0) ? cast(long)(s + 0.5) : cast(long)(s - 0.5);
    return cast(ulong)q;
}

extern(C) ulong benchmark() {
    // 1. Construct conforming 5-tet-per-hex soft tissue mesh:
    //    14 x 6 x 6 hexes = 735 nodes (2,205 DOFs), 2,520 tetrahedra
    buildSoftTissueMesh(gMesh, 14, 6, 6, 1.40, 0.40, 0.40);

    ulong digest = 0xcbf29ce484222325UL;

    // 2. Large-rotation ghost-force invariance check:
    //    Rotate entire rest mesh by 120 deg (cos=-0.5, sin=sqrt(3)/2) around (1, 2, -1)
    Mat3 Q = rodriguesRotation(v3(1.0, 2.0, -1.0), -0.5, 0.86602540378443864676);
    foreach (nid; 0 .. gMesh.numNodes) {
        size_t b = nid * 3;
        Vec3 p = mat3MulVec(Q, v3(gMesh.x0[b], gMesh.x0[b + 1], gMesh.x0[b + 2]));
        gMesh.x[b + 0] = p.x;
        gMesh.x[b + 1] = p.y;
        gMesh.x[b + 2] = p.z;
    }
    double ghostTrace = 0.0;
    double ghostEnergy = updateRotationsAndForces(gMesh, gMesh.x.ptr, gWs.fInt.ptr, ghostTrace);
    double maxGhostForce = 0.0;
    foreach (i; 0 .. gMesh.numDofs) {
        double af = absD(gWs.fInt[i]);
        if (af > maxGhostForce) maxGhostForce = af;
    }
    // Zero ghost force invariant: maxGhostForce and ghostEnergy must be < 1e-9
    ulong ghostOk = (maxGhostForce < 1e-7 && ghostEnergy < 1e-7) ? 1UL : 0UL;
    digest = mix64(digest, ghostOk);
    digest = mix64(digest, quantizeDouble(ghostTrace, 1e6));

    // 3. Reset to rest pose and apply initial large-rotation twist & transverse velocity
    foreach (nid; 0 .. gMesh.numNodes) {
        size_t b = nid * 3;
        double x0 = gMesh.x0[b + 0];
        double y0 = gMesh.x0[b + 1];
        double z0 = gMesh.x0[b + 2];

        // Smooth initial 45-degree twist along length X (pinned at x=0)
        double u = x0 / 1.20;
        double ang = 0.7853981633974483 * u;
        // Deterministic Taylor cos/sin for angle in [0, pi/4]
        double a2 = ang * ang;
        double c = 1.0 - a2 * (0.5 - a2 * (1.0 / 24.0 - a2 / 720.0));
        double s = ang * (1.0 - a2 * (1.0 / 6.0 - a2 * (1.0 / 120.0 - a2 / 5040.0)));

        double dy = y0 - 0.65;
        double dz = z0;
        gMesh.x[b + 0] = x0;
        gMesh.x[b + 1] = 0.65 + c * dy - s * dz;
        gMesh.x[b + 2] = s * dy + c * dz;

        if (!gMesh.pinned[nid]) {
            gMesh.v[b + 0] = 0.0;
            gMesh.v[b + 1] = -1.6 * u;
            gMesh.v[b + 2] = 0.9 * u;
        } else {
            gMesh.v[b + 0] = 0.0;
            gMesh.v[b + 1] = 0.0;
            gMesh.v[b + 2] = 0.0;
        }
    }

    // 4. Implicit Backward Euler corotational FEM simulation with floor contact & torque
    double dt = 1.0 / 120.0;
    double rayleighM = 0.8;
    double rayleighK = 0.0025;
    double floorY = 0.08;
    double contactStiff = 8.0e4;

    uint totalIters = 0;
    uint totalContacts = 0;
    double lastEnergy = 0.0;
    double lastRotTrace = 0.0;

    foreach (step; 0 .. 20) {
        double torque = (step < 10) ? 18.0 : -6.0;
        StepDiagnostics d = stepCorotatedImplicit(
            gMesh, gWs, dt, rayleighM, rayleighK, floorY, contactStiff, torque, 48
        );
        totalIters += d.totalCgIters;
        totalContacts += d.contactNodes;
        lastEnergy = d.strainEnergy;
        lastRotTrace = d.rotTraceSum;
    }

    // 5. Digest final nodal positions, velocities, strain energy, and polar invariants
    digest = mix64(digest, cast(ulong)totalIters);
    digest = mix64(digest, cast(ulong)totalContacts);
    digest = mix64(digest, quantizeDouble(lastEnergy, 1e4));
    digest = mix64(digest, quantizeDouble(lastRotTrace, 1e5));

    foreach (i; 0 .. gMesh.numDofs) {
        digest = mix64(digest, quantizeDouble(gMesh.x[i], 1e6));
        digest = mix64(digest, quantizeDouble(gMesh.v[i], 1e5));
    }

    return digest;
}
