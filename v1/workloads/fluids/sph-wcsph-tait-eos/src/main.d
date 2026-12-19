module main;

import kernel;
import sph;

extern (C) @nogc nothrow:

__gshared SphSystem g_sys;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_quant(ulong h, double v, double scale) {
    if (v != v) return fnv1a64_u64(h, 0xBADBADBADBADUL);
    long q = cast(long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a64_u64(h, cast(ulong)q);
}

ulong benchmark() {
    sph_init_dam_break(&g_sys);

    double dt = 0.0009;
    for (int step = 0; step < 90; step++) {
        bool shepard = (step > 0 && (step % 15) == 0);
        sph_step(&g_sys, dt, shepard);
    }

    // Verify dam column slumped forward and droplet splashed cleanly
    double max_x = 0.0;
    double ke = 0.0;
    for (int i = 0; i < g_sys.fluid_count; i++) {
        if (g_sys.x[i] > max_x) max_x = g_sys.x[i];
        ke += 0.5 * g_sys.mass * (g_sys.vx[i] * g_sys.vx[i] + g_sys.vy[i] * g_sys.vy[i]);
    }
    if (ke <= 0.0 || ke > 5000.0 || max_x < 0.5) {
        return 0xDEAD4001UL;
    }

    ulong checksum = 14695981039346656037UL;
    checksum = fnv1a64_quant(checksum, ke, 1e4);
    for (int i = 0; i < g_sys.fluid_count; i++) {
        checksum = fnv1a64_quant(checksum, g_sys.x[i], 1e5);
        checksum = fnv1a64_quant(checksum, g_sys.y[i], 1e5);
        checksum = fnv1a64_quant(checksum, g_sys.vx[i], 1e4);
        checksum = fnv1a64_quant(checksum, g_sys.vy[i], 1e4);
        checksum = fnv1a64_quant(checksum, g_sys.rho[i], 1e2);
        checksum = fnv1a64_quant(checksum, g_sys.p[i], 1e1);
    }

    return checksum;
}
