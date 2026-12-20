module main;

import grid;
import solver;

grid::RtGrid g_rt;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong verify_kat() {
    // 1. Flat stratified equilibrium (amp = 0): zero perturbation must yield zero baroclinic torque & low residual KE
    grid::init_stratification(&g_rt, 1.0f, 1.5f, 0.0f);
    grid::DiagStats eq = solver::step_and_measure(&g_rt, 1.0f, 1.5f, 0.002f, 0.008f);
    if (eq.max_baroclinic > 1e-5f || eq.kinetic_energy > 0.05f) {
        return 0xDEAD0001;
    }

    // 2. Perturbed Rayleigh-Taylor instability: kinetic energy, baroclinic torque, and mixing width must grow
    grid::init_stratification(&g_rt, 1.0f, 1.5f, 0.04f);
    grid::DiagStats s0 = solver::step_and_measure(&g_rt, 1.0f, 1.5f, 0.001f, 0.008f);
    grid::DiagStats s1 = s0;
    for (uint k = 0; k < 16; k++) {
        s1 = solver::step_and_measure(&g_rt, 1.0f, 1.5f, 0.001f, 0.008f);
    }
    if (s1.kinetic_energy <= s0.kinetic_energy || s1.mixing_width <= s0.mixing_width || s1.max_baroclinic < 0.01f) {
        return 0xDEAD0002;
    }
    return 0;
}

fn ulong run_rt_case(float rho_light, float rho_heavy, float amp, float nu, uint steps) {
    grid::init_stratification(&g_rt, rho_light, rho_heavy, amp);
    ulong h = 14695981039346656037;
    grid::DiagStats st;
    for (uint step = 0; step < steps; step++) {
        st = solver::step_and_measure(&g_rt, rho_light, rho_heavy, nu, 0.007f);
        if ((step & 7) == 7) {
            h = fnv1a64(h, (ulong)(uint)(int)(st.kinetic_energy * 1000.0f));
            h = fnv1a64(h, (ulong)(uint)(int)(st.mixing_width * 10000.0f));
            h = fnv1a64(h, (ulong)(uint)(int)(st.max_baroclinic * 100.0f));
        }
    }
    for (uint i = 0; i < grid::NCELLS; i++) {
        int qr = (int)(g_rt.rho[i] * 4096.0f);
        int qv = (int)(g_rt.vort[i] * 256.0f);
        h = fnv1a64(h, ((ulong)(uint)qr << 32) | (ulong)(uint)qv);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    // Case 1: Low Atwood number Boussinesq mushroom plume (At = 0.20)
    ulong h1 = run_rt_case(1.0f, 1.5f, 0.035f, 0.0008f, 32);
    // Case 2: High Atwood number Kelvin-Helmholtz rollup (At = 0.38)
    ulong h2 = run_rt_case(0.8f, 1.8f, 0.045f, 0.0005f, 32);

    ulong h = fnv1a64(14695981039346656037, h1);
    h = fnv1a64(h, h2);
    return h;
}
