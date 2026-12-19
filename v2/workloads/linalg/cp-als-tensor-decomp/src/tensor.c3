module tensor;

const int MAX_I = 32;
const int MAX_J = 28;
const int MAX_K = 24;
const int MAX_R = 12;
const int MAX_TENSOR_LEN = MAX_I * MAX_J * MAX_K;
const int MAX_KR_ROWS = MAX_I * MAX_J; // >= max(I*J, I*K, J*K) = 32*28 = 896

struct Tensor3D
{
    int dim_i;
    int dim_j;
    int dim_k;
    double norm_f;
    double[MAX_TENSOR_LEN] data;
}

struct CpFactors
{
    int dim_i;
    int dim_j;
    int dim_k;
    int rank;
    double[MAX_R] lambda;
    double[MAX_I * MAX_R] mat_a;
    double[MAX_J * MAX_R] mat_b;
    double[MAX_K * MAX_R] mat_c;
}

struct CpWorkspace
{
    double[MAX_KR_ROWS * MAX_R] kr_buf;
    double[MAX_I * MAX_R] mttkrp;
    double[MAX_R * MAX_R] gram_a;
    double[MAX_R * MAX_R] gram_b;
    double[MAX_R * MAX_R] gram_c;
    double[MAX_R * MAX_R] normal_mat;
    double[MAX_R * MAX_R] chol_l;
}

fn double cos_pure(double x)
{
    const double PI = 3.14159265358979323846;
    const double TWO_PI = 6.28318530717958647692;
    const double INV_TWO_PI = 0.15915494309189533577;
    long turns = (long)(x * INV_TWO_PI);
    x -= (double)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > PI * 0.5) { x = PI - x; sign = -1.0; }
    else if (x < -PI * 0.5) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * (0.0000248015873015873 - x2 * 2.755731922398589e-7)))));
}

fn double sin_pure(double x) @inline
{
    return cos_pure(x - 1.5707963267948966);
}

fn double sqrt_pure(double x)
{
    if (x <= 0.0) return 0.0;
    double g = x;
    int shift = 0;
    while (g >= 2.0) { g *= 0.25; shift += 1; }
    while (g < 0.5)  { g *= 4.0; shift -= 1; }
    double y = 0.5 * (1.0 + g);
    for (int it = 0; it < 7; it++)
    {
        y = 0.5 * (y + g / y);
    }
    while (shift > 0) { y *= 2.0; shift -= 1; }
    while (shift < 0) { y *= 0.5; shift += 1; }
    return y;
}

fn void synthesize_planted_tensor(Tensor3D* t, CpFactors* planted, int dim_i, int dim_j, int dim_k, int rank, double noise_amp)
{
    t.dim_i = dim_i;
    t.dim_j = dim_j;
    t.dim_k = dim_k;
    planted.dim_i = dim_i;
    planted.dim_j = dim_j;
    planted.dim_k = dim_k;
    planted.rank = rank;

    for (int r = 0; r < rank; r++)
    {
        planted.lambda[r] = 2.0 + 0.45 * (double)(rank - r);
        for (int i = 0; i < dim_i; i++)
        {
            double fi = (double)i / (double)dim_i;
            planted.mat_a[i * rank + r] = sin_pure(3.141592653589793 * (double)(r + 1) * (fi + 0.07 * (double)r))
                                        + 0.3 * cos_pure(6.283185307179586 * fi + 0.4 * (double)r);
        }
        for (int j = 0; j < dim_j; j++)
        {
            double fj = (double)j / (double)dim_j;
            planted.mat_b[j * rank + r] = cos_pure(3.141592653589793 * (double)(r + 1) * (fj + 0.05 * (double)r))
                                        + 0.25 * sin_pure(9.42477796076938 * fj - 0.3 * (double)r);
        }
        for (int k = 0; k < dim_k; k++)
        {
            double fk = (double)k / (double)dim_k;
            planted.mat_c[k * rank + r] = sin_pure(4.71238898038469 * fk + 0.6 * (double)(r + 1))
                                        + 0.35 * cos_pure(3.141592653589793 * (double)(r + 2) * fk);
        }
    }

    // Normalize planted columns so lambda holds true weights
    for (int r = 0; r < rank; r++)
    {
        double na = 0.0;
        double nb = 0.0;
        double nc = 0.0;
        for (int i = 0; i < dim_i; i++) { double v = planted.mat_a[i * rank + r]; na += v * v; }
        for (int j = 0; j < dim_j; j++) { double v = planted.mat_b[j * rank + r]; nb += v * v; }
        for (int k = 0; k < dim_k; k++) { double v = planted.mat_c[k * rank + r]; nc += v * v; }
        na = sqrt_pure(na);
        nb = sqrt_pure(nb);
        nc = sqrt_pure(nc);
        for (int i = 0; i < dim_i; i++) planted.mat_a[i * rank + r] /= na;
        for (int j = 0; j < dim_j; j++) planted.mat_b[j * rank + r] /= nb;
        for (int k = 0; k < dim_k; k++) planted.mat_c[k * rank + r] /= nc;
    }

    ulong rng = 0x13579BDF2468ACE0;
    double norm2 = 0.0;
    for (int i = 0; i < dim_i; i++)
    {
        for (int j = 0; j < dim_j; j++)
        {
            for (int k = 0; k < dim_k; k++)
            {
                double val = 0.0;
                for (int r = 0; r < rank; r++)
                {
                    val += planted.lambda[r]
                         * planted.mat_a[i * rank + r]
                         * planted.mat_b[j * rank + r]
                         * planted.mat_c[k * rank + r];
                }
                if (noise_amp > 0.0)
                {
                    rng += 0x9E3779B97F4A7C15;
                    ulong z = rng;
                    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
                    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
                    z ^= z >> 31;
                    double u = ((double)(uint)(z >> 40) / 16777216.0) * 2.0 - 1.0;
                    val += noise_amp * u;
                }
                int idx = (i * dim_j + j) * dim_k + k;
                t.data[idx] = val;
                norm2 += val * val;
            }
        }
    }
    t.norm_f = sqrt_pure(norm2);
}
