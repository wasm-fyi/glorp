module main;

import core.simd;
import vec3;
import spatial_hash;
import tangential_map;
import hertz_mindlin;
import hopper_sim;

@nogc nothrow:

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong hashFloat(ulong h, float x, float scale) {
    // Check finiteness without libc isfinite
    if (x != x || x > 1e12f || x < -1e12f) {
        return fnv1a64(h, 0xDEADBEEFUL);
    }
    float s = x * scale;
    if (s > 2000000000.0f) s = 2000000000.0f;
    if (s < -2000000000.0f) s = -2000000000.0f;
    int q = cast(int) s;
    return fnv1a64(h, cast(uint) q);
}

// Self-check 1: Two-grain oblique Hertz-Mindlin collision must induce spin via tangential shear
// and keep kinetic energy strictly bounded (passive viscoelastic contact).
bool selfCheckTwoGrainImpact() {
    resetWorld(&gWorld, 2);
    initGrain(&gWorld, 0, make4(-0.08f, 0.0f, 0.0f), make4(2.5f, 0.0f, 0.0f), 0.03f, 0);
    initGrain(&gWorld, 1, make4( 0.02f, 0.025f, 0.0f), make4(-2.0f, 0.0f, 0.0f), 0.03f, 1);

    float keInit = totalKineticEnergy(&gWorld);
    computeForces(&gWorld, 5e-5f, false, false);
    for (int s = 0; s < 400; ++s) {
        stepVerlet(&gWorld, 5e-5f, false, false);
    }
    float keFinal = totalKineticEnergy(&gWorld);

    // Must rebound cleanly without energy explosion, and tangential friction must spin up grain 0
    if (keFinal != keFinal || keFinal <= 0.0f || keFinal > keInit * 1.02f) return false;
    if (gWorld.vel[0][0] >= 0.0f || gWorld.vel[1][0] <= 0.0f) return false;
    if (fabsf32(gWorld.omega[0][2]) < 1.0f) return false;
    return true;
}

extern(C) ulong benchmark() {
    if (!selfCheckTwoGrainImpact()) {
        return 0xDEAD0001UL;
    }

    // Main workload: 560 polydisperse sand/gravel/pharma grains discharging through a conical hopper
    populateHopperScene(&gWorld);
    enum float DT = 1.4e-4f;
    computeForces(&gWorld, DT, true, true);

    for (int step = 0; step < 300; ++step) {
        stepVerlet(&gWorld, DT, true, true);
    }

    // Verify physical invariants: finite bounded kinetic energy, active discharge flow, active tangential map
    float ke = totalKineticEnergy(&gWorld);
    if (ke != ke || ke < 0.0f || ke > 500.0f) {
        return 0xDEAD0002UL;
    }
    if (gWorld.tmap.activeCount < 50) {
        return 0xDEAD0003UL;
    }

    size_t discharged = 0;
    ulong h = 14695981039346656037UL;
    h = fnv1a64(h, cast(ulong) gWorld.tmap.activeCount);

    for (size_t i = 0; i < gWorld.count; ++i) {
        float4 p = gWorld.pos[i];
        float4 v = gWorld.vel[i];
        float4 w = gWorld.omega[i];
        if (p[1] < 0.35f) discharged++;
        h = hashFloat(h, p[0], 10000.0f);
        h = hashFloat(h, p[1], 10000.0f);
        h = hashFloat(h, p[2], 10000.0f);
        h = hashFloat(h, v[0], 1000.0f);
        h = hashFloat(h, v[1], 1000.0f);
        h = hashFloat(h, v[2], 1000.0f);
        h = hashFloat(h, w[0], 100.0f);
        h = hashFloat(h, w[1], 100.0f);
        h = hashFloat(h, w[2], 100.0f);
    }

    if (discharged == 0) {
        return 0xDEAD0004UL;
    }

    h = fnv1a64(h, cast(ulong) discharged);
    h = hashFloat(h, ke, 1000.0f);
    h = hashFloat(h, cast(float) gWorld.totalNormalImpulse, 1000.0f);
    return h;
}
