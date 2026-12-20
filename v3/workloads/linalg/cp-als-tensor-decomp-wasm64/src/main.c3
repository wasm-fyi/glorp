module main;
import tensor;
import cp_als;

tensor::Tensor3D g_tensor;
tensor::CpFactors g_planted;
tensor::CpFactors g_factors;
tensor::CpWorkspace g_ws;

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong hash_cp_result(ulong h, cp_als::CpResult res, tensor::CpFactors* f)
{
    h = fnv1a64(h, (ulong)res.sweeps);
    h = fnv1a64(h, (ulong)(long)(res.fit * 1e6));

    // Sort lambda descending so factor permutation invariance does not perturb checksum
    double[tensor::MAX_R] sorted_lam;
    for (int r = 0; r < f.rank; r++) sorted_lam[r] = f.lambda[r];
    for (int i = 0; i < f.rank; i++)
    {
        for (int j = i + 1; j < f.rank; j++)
        {
            if (sorted_lam[j] > sorted_lam[i])
            {
                double tmp = sorted_lam[i];
                sorted_lam[i] = sorted_lam[j];
                sorted_lam[j] = tmp;
            }
        }
    }
    for (int r = 0; r < f.rank; r++)
    {
        h = fnv1a64(h, (ulong)(long)(sorted_lam[r] * 1e5));
    }

    // Hash factor Frobenius / absolute sums (invariant to sign flips)
    double sum_abs_a = 0.0;
    double sum_abs_b = 0.0;
    double sum_abs_c = 0.0;
    for (int x = 0; x < f.dim_i * f.rank; x++)
    {
        double v = f.mat_a[x];
        sum_abs_a += (v < 0.0) ? -v : v;
    }
    for (int x = 0; x < f.dim_j * f.rank; x++)
    {
        double v = f.mat_b[x];
        sum_abs_b += (v < 0.0) ? -v : v;
    }
    for (int x = 0; x < f.dim_k * f.rank; x++)
    {
        double v = f.mat_c[x];
        sum_abs_c += (v < 0.0) ? -v : v;
    }
    h = fnv1a64(h, (ulong)(long)(sum_abs_a * 1e4));
    h = fnv1a64(h, (ulong)(long)(sum_abs_b * 1e4));
    h = fnv1a64(h, (ulong)(long)(sum_abs_c * 1e4));
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    // Case 1: Clean planted rank-6 tensor (28 x 24 x 20)
    tensor::synthesize_planted_tensor(&g_tensor, &g_planted, 28, 24, 20, 6, 0.0);
    cp_als::CpResult r1 = cp_als::run_cp_als(&g_tensor, &g_factors, &g_ws, 6, 120);
    if (!(r1.fit > 0.98)) return 0xDEAD0001;
    h = hash_cp_result(h, r1, &g_factors);

    // Case 2: Noisy planted rank-8 tensor (32 x 28 x 24)
    tensor::synthesize_planted_tensor(&g_tensor, &g_planted, 32, 28, 24, 8, 0.004);
    cp_als::CpResult r2 = cp_als::run_cp_als(&g_tensor, &g_factors, &g_ws, 8, 120);
    if (!(r2.fit > 0.92)) return 0xDEAD0002;
    h = hash_cp_result(h, r2, &g_factors);

    return h;
}
