module main;

import math3d;
import cubemap;
import sh_irradiance;

extern(C) @nogc nothrow:

private __gshared Cubemap g_cubemap;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong fnv1a64_v3(ulong h, Vec3 v) {
    long qx = cast(long)(v.x * 4096.0f);
    long qy = cast(long)(v.y * 4096.0f);
    long qz = cast(long)(v.z * 4096.0f);
    h = fnv1a64_u64(h, cast(ulong)qx);
    h = fnv1a64_u64(h, cast(ulong)qy);
    h = fnv1a64_u64(h, cast(ulong)qz);
    return h;
}

private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private uint verify_golden(ref ulong h) {
    // 1. Constant unit cubemap -> solid angle integral = 4*pi, L0 = sqrt(4*pi), L1/L2 ~ 0, irradiance = pi
    fill_constant_cubemap(g_cubemap, Vec3(1.0f, 1.0f, 1.0f));
    SH2Coeffs sh_const;
    double omega = project_cubemap_to_sh(g_cubemap, sh_const);
    double four_pi = 4.0 * 3.14159265358979323846;
    if (omega < four_pi - 0.02 || omega > four_pi + 0.02) return 1;

    float expected_c0 = 3.5449077f; // sqrt(4*pi)
    if (fabs_f(sh_const.c[0].x - expected_c0) > 0.01f) return 2;
    for (int k = 1; k < 9; k++) {
        if (fabs_f(sh_const.c[k].x) > 0.005f) return 3;
    }

    Vec3 test_n = v3_norm(Vec3(0.4f, 0.7f, -0.5f));
    Vec3 irr_const = eval_sh_irradiance(sh_const, test_n);
    if (fabs_f(irr_const.x - PI) > 0.01f || fabs_f(irr_const.y - PI) > 0.01f) return 4;
    h = fnv1a64_v3(h, irr_const);

    // 2. Procedural skybox: verify seamless edge continuity across cube face boundaries
    Vec3 sun = v3_norm(Vec3(0.55f, 0.42f, -0.72f));
    generate_skybox(g_cubemap, sun);

    Vec3[6] edge_dirs = [
        v3_norm(Vec3(1.0f, 0.35f,  1.0f)),
        v3_norm(Vec3(1.0f, 1.0f,  -0.25f)),
        v3_norm(Vec3(-1.0f, -0.4f, 1.0f)),
        v3_norm(Vec3(0.2f, 1.0f,   1.0f)),
        v3_norm(Vec3(-1.0f, 1.0f, -1.0f)),
        v3_norm(Vec3(1.0f, -1.0f, -1.0f)),
    ];
    for (int i = 0; i < 6; i++) {
        Vec3 e = edge_dirs[i];
        Vec3 a = sample_cubemap_seamless(g_cubemap, v3_norm(Vec3(e.x + 1e-4f, e.y - 1e-4f, e.z + 1e-4f)));
        Vec3 b = sample_cubemap_seamless(g_cubemap, v3_norm(Vec3(e.x - 1e-4f, e.y + 1e-4f, e.z - 1e-4f)));
        if (fabs_f(a.x - b.x) > 0.05f || fabs_f(a.y - b.y) > 0.05f || fabs_f(a.z - b.z) > 0.05f) {
            return 5;
        }
        h = fnv1a64_v3(h, a);
    }

    // 3. SH irradiance vs brute-force cosine-weighted cubemap integral agrees closely
    SH2Coeffs sh_sky;
    project_cubemap_to_sh(g_cubemap, sh_sky);
    Vec3 up_n = Vec3(0.0f, 1.0f, 0.0f);
    Vec3 sh_up = eval_sh_irradiance(sh_sky, up_n);
    Vec3 ref_up = eval_cubemap_irradiance_ref(g_cubemap, up_n);
    if (fabs_f(sh_up.x - ref_up.x) > 0.35f || fabs_f(sh_up.y - ref_up.y) > 0.35f) {
        return 6;
    }
    h = fnv1a64_v3(h, sh_up);

    return 0;
}

ulong benchmark() {
    ulong h = 0xcbf29ce484222325UL;
    uint err = verify_golden(h);
    if (err != 0) return 0xDEAD0000UL | err;

    // Project 3 sun-angle skyboxes and evaluate both seamless specular cubemap sampling
    // and 2nd-order SH diffuse irradiance across a dense spherical normal/view grid.
    Vec3[3] suns = [
        v3_norm(Vec3( 0.60f, 0.35f, -0.71f)),
        v3_norm(Vec3(-0.45f, 0.78f,  0.43f)),
        v3_norm(Vec3( 0.15f, 0.12f,  0.98f)),
    ];

    ulong rng = 0x51a7c0be93d4e211UL;
    SH2Coeffs sh;

    for (int s = 0; s < 3; s++) {
        generate_skybox(g_cubemap, suns[s]);
        project_cubemap_to_sh(g_cubemap, sh);

        for (int k = 0; k < 9; k++) {
            h = fnv1a64_v3(h, sh.c[k]);
        }

        // Shade 512 surface points with view-reflection seamless cubemap + SH diffuse
        for (int i = 0; i < 512; i++) {
            float u = (cast(float)(splitmix64(rng) & 0xFFFF) / 32768.0f) - 1.0f;
            float phi = (cast(float)(splitmix64(rng) & 0xFFFF) / 65536.0f) * (2.0f * PI);
            float r = sqrt_f(clamp_f(1.0f - u * u, 0.0f, 1.0f));
            Vec3 n = Vec3(r * cos_f(phi), u, r * sin_f(phi));

            float vu = (cast(float)(splitmix64(rng) & 0xFFFF) / 32768.0f) - 1.0f;
            float vphi = (cast(float)(splitmix64(rng) & 0xFFFF) / 65536.0f) * (2.0f * PI);
            float vr = sqrt_f(clamp_f(1.0f - vu * vu, 0.0f, 1.0f));
            Vec3 v_dir = Vec3(vr * cos_f(vphi), vu, vr * sin_f(vphi));

            float ndotv = v3_dot(n, v_dir);
            Vec3 refl = v3_sub(v3_scale(n, 2.0f * ndotv), v_dir);

            Vec3 diff_irr = eval_sh_irradiance(sh, n);
            Vec3 spec_env = sample_cubemap_seamless(g_cubemap, refl);

            // Schlick Fresnel approximation + Lambertian albedo combine
            float f0 = 0.04f;
            float om = clamp_f(1.0f - fabs_f(ndotv), 0.0f, 1.0f);
            float fresnel = f0 + (1.0f - f0) * (om * om * om * om * om);
            Vec3 albedo = Vec3(0.62f, 0.56f, 0.48f);
            Vec3 shaded = v3_add(
                v3_scale(v3_mul(albedo, diff_irr), INV_PI * (1.0f - fresnel)),
                v3_scale(spec_env, fresnel)
            );
            h = fnv1a64_v3(h, shaded);
        }
    }

    return h;
}
