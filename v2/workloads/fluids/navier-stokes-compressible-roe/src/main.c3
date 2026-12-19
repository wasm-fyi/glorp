module main;
import types;
import solver;

EulerGrid g_euler;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    solver::init_supersonic_step(&g_euler);
    solver::step_tvd_rk2(&g_euler, 42);

    ulong h = 14695981039346656037;
    float max_rho = 0.0f;
    float min_rho = 100.0f;
    float max_p = 0.0f;
    int supersonic_cells = 0;
    int subsonic_cells = 0;

    for (int iy = 0; iy < types::NY; iy++)
    {
        for (int ix = 0; ix < types::NX; ix++)
        {
            int c = types::idx(ix, iy);
            if (g_euler.solid[c]) continue;

            StateVec w = types::cons_to_prim(g_euler.u[c]);
            float rho = w[0];
            float u = w[1];
            float v = w[2];
            float p = w[3];
            float sound = types::sqrt_s(types::GAMMA * p / rho);
            float mach = types::sqrt_s(u * u + v * v) / sound;

            if (rho > max_rho) max_rho = rho;
            if (rho < min_rho) min_rho = rho;
            if (p > max_p) max_p = p;
            if (mach >= 1.0f) { supersonic_cells++; }
            else { subsonic_cells++; }

            // Quantize [rho, u, v, p] using SIMD vector scale + float-to-int truncation
            StateVec scaled = w * (float[<4>]){ 1000.0f, 1000.0f, 1000.0f, 1000.0f };
            int[<4>] q = (int[<4>])scaled;
            ulong packed = ((ulong)(uint)q[0] << 48) ^ ((ulong)(uint)q[1] << 32) ^
                           ((ulong)(uint)q[2] << 16) ^ (ulong)(uint)q[3];
            h = fnv1a_u64(h, packed);
        }
    }

    // Verify shock compression & subsonic pocket behind bow shock + Prandtl-Meyer expansion
    if (max_rho < 2.2f || max_p < 2.5f || subsonic_cells < 10 || supersonic_cells < 800)
    {
        return 0xDEAD0001;
    }

    h = fnv1a_u64(h, (ulong)supersonic_cells);
    h = fnv1a_u64(h, (ulong)subsonic_cells);
    h = fnv1a_u64(h, (ulong)(int)(max_p * 10000.0f));
    return h;
}
