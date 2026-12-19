module main;
import csr_ic0;
import pcg;

csr_ic0::CsrSpdMatrix g_A;
pcg::PcgWorkspace g_ws;
double[csr_ic0::MAT_N] g_b;
double[csr_ic0::MAT_N] g_x_pcg;
double[csr_ic0::MAT_N] g_x_cg;

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    // Problem 1: Heterogeneous isotropic diffusion-reaction PDE
    csr_ic0::assemble_pde_csr(&g_A, &g_b[0], 1.0, 1.0, 2.5);
    if (!csr_ic0::factor_ic0(&g_A, 0.0)) return 0xDEAD0001;

    pcg::PcgResult r_pcg1 = pcg::solve_pcg(&g_A, &g_b[0], &g_x_pcg[0], &g_ws, true, 120, 1e-10);
    pcg::PcgResult r_cg1  = pcg::solve_pcg(&g_A, &g_b[0], &g_x_cg[0], &g_ws, false, 240, 1e-10);

    if (!(r_pcg1.rel_res < 1e-9) || !(r_cg1.rel_res < 1e-9)) return 0xDEAD0002;
    if (r_pcg1.iterations >= r_cg1.iterations) return 0xDEAD0003;

    h = fnv1a64(h, (ulong)r_pcg1.iterations);
    h = fnv1a64(h, (ulong)r_cg1.iterations);
    for (int i = 0; i < csr_ic0::MAT_N; i++)
    {
        double qv = g_x_pcg[i] * 1e7;
        if (qv > 1e12) qv = 1e12;
        if (qv < -1e12) qv = -1e12;
        h = fnv1a64(h, (ulong)(long)qv);
    }

    // Problem 2: Strongly anisotropic diffusion (kx = 12.0, ky = 0.4)
    csr_ic0::assemble_pde_csr(&g_A, &g_b[0], 12.0, 0.4, 1.2);
    if (!csr_ic0::factor_ic0(&g_A, 0.0)) return 0xDEAD0004;

    pcg::PcgResult r_pcg2 = pcg::solve_pcg(&g_A, &g_b[0], &g_x_pcg[0], &g_ws, true, 160, 1e-10);
    if (!(r_pcg2.rel_res < 1e-9)) return 0xDEAD0005;

    h = fnv1a64(h, (ulong)r_pcg2.iterations);
    h = fnv1a64(h, (ulong)g_A.l_nnz);
    for (int i = 0; i < csr_ic0::MAT_N; i++)
    {
        double qv = g_x_pcg[i] * 1e7;
        if (qv > 1e12) qv = 1e12;
        if (qv < -1e12) qv = -1e12;
        h = fnv1a64(h, (ulong)(long)qv);
    }

    return h;
}
