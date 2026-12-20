module main;
import advect;

FluidGrid g_grid;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    advect::init_grid(&g_grid);
    advect::step_grid(&g_grid, 36, 0.45f);

    ulong h = 14695981039346656037;
    float total_dye = 0.0f;
    float max_phi = 0.0f;
    float min_phi = 1.0f;

    for (int i = 0; i < advect::NCELLS; i++)
    {
        float p = g_grid.phi[i];
        total_dye += p;
        if (p > max_phi) max_phi = p;
        if (p < min_phi) min_phi = p;

        // Exercise sign-extension from signed 16-bit quantized vorticity & scalar values
        short q_phi = (short)(p * 4096.0f);
        ichar q_vel = (ichar)advect::clampf(g_grid.u[i] * 32.0f, -127.0f, 127.0f);
        int ext_phi = (int)q_phi;
        int ext_vel = (int)q_vel;
        ulong packed = ((ulong)(uint)ext_phi << 32) ^ (ulong)(uint)ext_vel;
        h = fnv1a_u64(h, packed);
    }

    // Verify unconditional MacCormack stability (no blowup or negative overshoot)
    if (min_phi < -0.001f || max_phi > 1.05f || total_dye < 100.0f)
    {
        return 0xDEAD0001;
    }

    h = fnv1a_u64(h, (ulong)(int)(total_dye * 1000.0f));
    return h;
}
