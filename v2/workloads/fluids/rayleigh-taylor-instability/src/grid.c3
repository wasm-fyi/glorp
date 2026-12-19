module grid;

const uint NX = 48;
const uint NY = 64;
const uint NCELLS = NX * NY;
const float DX = 1.0f / (float)NX;
const float GRAV = 9.81f;

struct RtGrid {
    float[NCELLS] u;      // x-velocity at cell centers (collocated-MAC hybrid with staggered face projection)
    float[NCELLS] v;      // y-velocity
    float[NCELLS] u_tmp;
    float[NCELLS] v_tmp;
    float[NCELLS] rho;    // density stratification field
    float[NCELLS] rho_tmp;
    float[NCELLS] p;      // pressure
    float[NCELLS] div;    // velocity divergence
    float[NCELLS] vort;   // baroclinic vorticity omega_z
}

struct DiagStats {
    float total_mass;
    float kinetic_energy;
    float mixing_width;
    float max_baroclinic;
}

fn float pure_exp(float x) {
    if (x < -20.0f) return 0.0f;
    if (x > 20.0f) return 485165195.0f;
    // Range reduction e^x = 2^k * e^r using ln(2) = 0.69314718f
    int k = (int)(x * 1.44269504f + (x >= 0.0f ? 0.5f : -0.5f));
    float r = x - (float)k * 0.69314718f;
    float r2 = r * r;
    float er = 1.0f + r + 0.5f * r2 + (r2 * r) * (1.0f / 6.0f) + (r2 * r2) * (1.0f / 24.0f)
             + (r2 * r2 * r) * (1.0f / 120.0f);
    if (k >= 0) {
        for (int i = 0; i < k; i++) er *= 2.0f;
    } else {
        for (int i = 0; i < -k; i++) er *= 0.5f;
    }
    return er;
}

fn float pure_tanh(float x) {
    if (x > 8.0f) return 1.0f;
    if (x < -8.0f) return -1.0f;
    float e2 = pure_exp(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
}

fn float pure_cos(float x) {
    const float TAU = 6.28318530718f;
    const float PI = 3.14159265359f;
    x = x + PI * 0.5f;
    int k = (int)(x / TAU + (x >= 0.0f ? 0.5f : -0.5f));
    x -= (float)k * TAU;
    if (x > PI * 0.5f) { x = PI - x; }
    else if (x < -PI * 0.5f) { x = -PI - x; }
    float x2 = x * x;
    return x * (1.0f - x2 / 6.0f * (1.0f - x2 / 20.0f * (1.0f - x2 / 42.0f)));
}

fn uint wrap_x(int x) @inline {
    if (x < 0) return (uint)(x + (int)NX);
    if (x >= (int)NX) return (uint)(x - (int)NX);
    return (uint)x;
}

fn uint clamp_y(int y) @inline {
    if (y < 0) return 0;
    if (y >= (int)NY) return NY - 1;
    return (uint)y;
}

fn void init_stratification(RtGrid* g, float rho_light, float rho_heavy, float amp) {
    for (uint i = 0; i < NCELLS; i++) {
        g.u[i] = 0.0f;
        g.v[i] = 0.0f;
        g.u_tmp[i] = 0.0f;
        g.v_tmp[i] = 0.0f;
        g.p[i] = 0.0f;
        g.div[i] = 0.0f;
        g.vort[i] = 0.0f;
    }

    const float TAU = 6.28318530718f;
    float y_mid = 0.5f * (float)NY * DX;
    float inv_thick = 1.0f / (2.2f * DX);

    for (uint y = 0; y < NY; y++) {
        float fy = ((float)y + 0.5f) * DX;
        for (uint x = 0; x < NX; x++) {
            float fx = ((float)x + 0.5f) * DX;
            // Multi-mode perturbation along horizontal interface (heavy on top: y > y_mid)
            float pert = amp * (pure_cos(TAU * fx)
                                + 0.45f * pure_cos(2.0f * TAU * fx + 0.7f)
                                + 0.25f * pure_cos(3.0f * TAU * fx - 0.4f));
            float s = pure_tanh((fy - (y_mid + pert)) * inv_thick);
            g.rho[y * NX + x] = 0.5f * (rho_heavy + rho_light) + 0.5f * (rho_heavy - rho_light) * s;
        }
    }

    // Initialize hydrostatic background pressure: dp/dy = -g * (rho - rho0)
    float rho0 = 0.5f * (rho_heavy + rho_light);
    for (uint x = 0; x < NX; x++) {
        float p_acc = 0.0f;
        for (int y = (int)NY - 1; y >= 0; y--) {
            uint idx = (uint)y * NX + x;
            p_acc += GRAV * (g.rho[idx] - rho0) * DX;
            g.p[idx] = p_acc;
        }
    }
}
