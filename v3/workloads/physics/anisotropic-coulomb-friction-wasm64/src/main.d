module main;

import core.simd;
import math_wasm;
import cone_proj;
import friction;

@nogc nothrow:

__gshared FrictionWorld g_world;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

/// Saturating float-to-int quantization so binary genuinely uses Wasm2 trunc_sat + simd128.
pragma(inline, true)
ulong hashVec4Sat(ulong h, float4 v, float scale) {
    float4 s = v * splat4(scale);
    foreach (lane; 0 .. 4) {
        float x = s[lane];
        if (x > 2147483000.0f) x = 2147483000.0f;
        if (x < -2147483000.0f) x = -2147483000.0f;
        int q = cast(int)x;
        h = fnv1a64(h, cast(ulong)cast(uint)q);
    }
    return h;
}

/// Scenario 1: 16 ice-skating blade bodies carving curved turns (extreme longitudinal vs lateral anisotropy).
ulong runIceSkatesScenario(ulong h, ConeModel model) {
    enum size_t N_SKATES = 16;
    g_world.reset(N_SKATES, N_SKATES * 2, 1.0 / 120.0);

    ulong rng = 0x5CA7_2026_0001_0001UL;
    foreach (i; 0 .. N_SKATES) {
        double angle = cast(double)i * (6.283185307179586 / cast(double)N_SKATES);
        double rad = 3.0 + 0.25 * cast(double)(i & 3);
        float px = cast(float)(rad * cosD(angle));
        float pz = cast(float)(rad * sinD(angle));
        g_world.bodies[i].pos = vec4(px, 0.25f, pz, 0.0f);

        // Skater launches with tangential + slight radial drift velocity
        float vx = cast(float)(-4.5 * sinD(angle) + 0.8 * cosD(angle));
        float vz = cast(float)(4.5 * cosD(angle) + 0.8 * sinD(angle));
        g_world.bodies[i].vel = vec4(vx, -0.05f, vz, 0.0f);
        g_world.bodies[i].omega = vec4(0.0f, 0.65f, 0.0f, 0.0f);
        g_world.bodies[i].inv_mass = 1.0f / 68.0f;
        g_world.bodies[i].inv_inertia = 1.0f / 8.5f;
        g_world.bodies[i].ext_force = vec4(0.0f, -68.0f * 9.81f, 0.0f, 0.0f);
        g_world.bodies[i].ext_torque = vec4(0.0f, 1.8f * cast(float)sinD(cast(double)i), 0.0f, 0.0f);

        // Front and heel blade contact points per skate
        foreach (end; 0 .. 2) {
            size_t cidx = i * 2 + end;
            double heading = angle + 1.5707963267948966 + 0.12 * cast(double)(splitmix64(rng) & 7);
            float ct = cast(float)cosD(heading);
            float st = cast(float)sinD(heading);
            float arm = (end == 0) ? 0.14f : -0.14f;

            auto row = &g_world.contacts[cidx];
            row.body_idx = i;
            row.r = vec4(arm * ct, -0.25f, arm * st, 0.0f);
            row.n = vec4(0.0f, 1.0f, 0.0f, 0.0f);
            row.t1 = vec4(ct, 0.0f, st, 0.0f);   /* blade edge: ultra-low friction */
            row.t2 = vec4(-st, 0.0f, ct, 0.0f);  /* cross-blade bite: high friction */
            row.mu1_s = 0.022;
            row.mu1_k = 0.012;
            row.mu2_s = 0.88;
            row.mu2_k = 0.72;
            row.c_visc1 = 0.35;
            row.c_visc2 = 2.40;
            row.penetration = 0.0012;
        }
    }

    foreach (step_idx; 0 .. 50) {
        // Dynamically reorient blade tangent frame with body yaw & lean
        double yaw_rate = 0.45 * sinD(cast(double)step_idx * 0.12);
        foreach (i; 0 .. N_SKATES) {
            g_world.bodies[i].ext_torque = vec4(0.0f, cast(float)(4.0 * yaw_rate), 0.0f, 0.0f);
            foreach (end; 0 .. 2) {
                auto row = &g_world.contacts[i * 2 + end];
                double dth = cast(double)g_world.bodies[i].omega[1] * g_world.dt;
                double c = cosD(dth);
                double s = sinD(dth);
                double t1x = cast(double)row.t1[0];
                double t1z = cast(double)row.t1[2];
                float nx = cast(float)(c * t1x - s * t1z);
                float nz = cast(float)(s * t1x + c * t1z);
                row.t1 = vec4(nx, 0.0f, nz, 0.0f);
                row.t2 = vec4(-nz, 0.0f, nx, 0.0f);
            }
        }
        SimStats st = g_world.step(model, 16);
        if ((step_idx % 10) == 9) {
            h = fnv1a64(h, cast(ulong)roundI64(st.total_ke * 1000.0));
            h = fnv1a64(h, cast(ulong)roundI64(st.total_t1_impulse * 1e6));
            h = fnv1a64(h, cast(ulong)roundI64(st.total_t2_impulse * 1e6));
            h = fnv1a64(h, cast(ulong)roundI64(st.complementarity_err * 1e9));
        }
    }

    foreach (i; 0 .. N_SKATES) {
        h = hashVec4Sat(h, g_world.bodies[i].pos, 10000.0f);
        h = hashVec4Sat(h, g_world.bodies[i].vel, 10000.0f);
    }
    return h;
}

/// Scenario 2: 12 four-wheel chassis bodies under anisotropic tire-asphalt cornering + braking.
ulong runTireCorneringScenario(ulong h, ConeModel model) {
    enum size_t N_CARS = 12;
    g_world.reset(N_CARS, N_CARS * 4, 1.0 / 100.0);

    static immutable float[4] WX = [ 1.3f,  1.3f, -1.3f, -1.3f];
    static immutable float[4] WZ = [-0.8f,  0.8f, -0.8f,  0.8f];

    foreach (i; 0 .. N_CARS) {
        double phase = cast(double)i * 0.41;
        g_world.bodies[i].pos = vec4(cast(float)(i * 4), 0.45f, 0.0f, 0.0f);
        g_world.bodies[i].vel = vec4(cast(float)(14.0 + 1.5 * cosD(phase)), -0.1f, cast(float)(3.2 * sinD(phase)), 0.0f);
        g_world.bodies[i].omega = vec4(0.0f, cast(float)(0.45 * cosD(phase)), 0.0f, 0.0f);
        g_world.bodies[i].inv_mass = 1.0f / 1250.0f;
        g_world.bodies[i].inv_inertia = 1.0f / 1800.0f;
        g_world.bodies[i].ext_force = vec4(-850.0f, -1250.0f * 9.81f, cast(float)(600.0 * sinD(phase)), 0.0f);
        g_world.bodies[i].ext_torque = vec4(0.0f, 420.0f * cast(float)cosD(phase), 0.0f, 0.0f);

        foreach (w; 0 .. 4) {
            size_t cidx = i * 4 + w;
            // Front wheels steered at slip angle delta
            double steer = (w < 2) ? (0.18 * sinD(phase + 0.5)) : 0.0;
            float ct = cast(float)cosD(steer);
            float st = cast(float)sinD(steer);

            auto row = &g_world.contacts[cidx];
            row.body_idx = i;
            row.r = vec4(WX[w], -0.45f, WZ[w], 0.0f);
            row.n = vec4(0.0f, 1.0f, 0.0f, 0.0f);
            row.t1 = vec4(ct, 0.0f, st, 0.0f);   /* longitudinal tire grip */
            row.t2 = vec4(-st, 0.0f, ct, 0.0f);  /* lateral cornering grip */
            row.mu1_s = 1.18;
            row.mu1_k = 0.94;
            row.mu2_s = 0.86;
            row.mu2_k = 0.71;
            row.c_visc1 = 18.0;
            row.c_visc2 = 34.0;
            row.penetration = 0.0020;
        }
    }

    foreach (step_idx; 0 .. 40) {
        SimStats st = g_world.step(model, 18);
        if ((step_idx % 10) == 9) {
            h = fnv1a64(h, cast(ulong)roundI64(st.total_ke));
            h = fnv1a64(h, cast(ulong)roundI64(st.total_normal_impulse * 100.0));
            h = fnv1a64(h, cast(ulong)roundI64(st.total_t1_impulse * 100.0));
            h = fnv1a64(h, cast(ulong)roundI64(st.total_t2_impulse * 100.0));
        }
    }

    foreach (i; 0 .. N_CARS) {
        h = hashVec4Sat(h, g_world.bodies[i].pos, 1000.0f);
        h = hashVec4Sat(h, g_world.bodies[i].vel, 1000.0f);
        h = hashVec4Sat(h, g_world.bodies[i].omega, 10000.0f);
    }
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;
    h = runIceSkatesScenario(h, ConeModel.EllipticNewton);
    h = runIceSkatesScenario(h, ConeModel.Pyramid8);
    h = runTireCorneringScenario(h, ConeModel.EllipticNewton);
    h = runTireCorneringScenario(h, ConeModel.Pyramid8);
    return h;
}
