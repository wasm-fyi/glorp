module math3d;

const double PI = 3.14159265358979323846;
const double HALF_PI = 1.57079632679489661923;
const double INV_HALF_PI = 0.63661977236758134308;
const double LN2 = 0.69314718055994530942;
const double INV_LN2 = 1.44269504088896340736;

fn double fabs_d(double x) @inline
{
    return x < 0.0 ? -x : x;
}

fn int floor_i(double x) @inline
{
    int i = (int)x;
    return ((double)i > x) ? (i - 1) : i;
}

fn double clamp_d(double x, double lo, double hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

/// Deterministic IEEE-754 double square root using bit-level exponent halving + Newton-Raphson.
fn double sqrt_d(double x)
{
    if (x <= 0.0) return 0.0;
    // Scale into [0.5, 2.0) by powers of 4
    double m = x;
    double scale = 1.0;
    while (m >= 4.0)
    {
        m *= 0.25;
        scale *= 2.0;
    }
    while (m < 0.25)
    {
        m *= 4.0;
        scale *= 0.5;
    }
    double y = 0.5 * (m + 1.0);
    y = 0.5 * (y + m / y);
    y = 0.5 * (y + m / y);
    y = 0.5 * (y + m / y);
    y = 0.5 * (y + m / y);
    y = 0.5 * (y + m / y);
    return y * scale;
}

/// Deterministic sin/cos via quadrant range reduction and degree-11 Taylor polynomial.
fn void sincos_d(double x, double* out_s, double* out_c)
{
    double kf = x * INV_HALF_PI;
    int k = (kf >= 0.0) ? (int)(kf + 0.5) : (int)(kf - 0.5);
    double r = x - (double)k * HALF_PI;
    double r2 = r * r;

    double s = r * (1.0 + r2 * (-1.0 / 6.0 + r2 * (1.0 / 120.0 + r2 * (-1.0 / 5040.0 + r2 * (1.0 / 362880.0)))));
    double c = 1.0 + r2 * (-0.5 + r2 * (1.0 / 24.0 + r2 * (-1.0 / 720.0 + r2 * (1.0 / 40320.0))));

    int q = k & 3;
    if (q == 0)
    {
        *out_s = s;
        *out_c = c;
    }
    else if (q == 1)
    {
        *out_s = c;
        *out_c = -s;
    }
    else if (q == 2)
    {
        *out_s = -s;
        *out_c = -c;
    }
    else
    {
        *out_s = -c;
        *out_c = s;
    }
}

/// Deterministic natural exponential for x in [-40, 40].
fn double exp_d(double x)
{
    if (x < -40.0) return 0.0;
    if (x > 40.0) x = 40.0;

    double kf = x * INV_LN2;
    int k = (kf >= 0.0) ? (int)(kf + 0.5) : (int)(kf - 0.5);
    double r = x - (double)k * LN2;

    // Horner evaluation of exp(r) on [-ln(2)/2, ln(2)/2]
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
               r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 + r * (1.0 / 40320.0))))))));

    if (k > 0)
    {
        for (int i = 0; i < k; i++) p *= 2.0;
    }
    else if (k < 0)
    {
        for (int i = 0; i < -k; i++) p *= 0.5;
    }
    return p;
}

/// Deterministic natural log for x > 0.
fn double ln_d(double x)
{
    if (x <= 1.0e-30) return -69.07755278982137;
    int k = 0;
    double m = x;
    while (m >= 1.4142135623730951)
    {
        m *= 0.5;
        k++;
    }
    while (m < 0.7071067811865475)
    {
        m *= 2.0;
        k--;
    }
    double t = (m - 1.0) / (m + 1.0);
    double t2 = t * t;
    double poly = 2.0 * t * (1.0 + t2 * (1.0 / 3.0 + t2 * (1.0 / 5.0 +
                  t2 * (1.0 / 7.0 + t2 * (1.0 / 9.0 + t2 * (1.0 / 11.0))))));
    return poly + (double)k * LN2;
}

/// SIMD128 4-lane dot product of first 3 lanes (emits native Wasm f32x4.mul / f32x4.add).
fn float dot3_f4(float[<4>] a, float[<4>] b) @inline
{
    float[<4>] p = a * b;
    return p[0] + p[1] + p[2];
}

/// SIMD128 3x3 matrix * 3-vector using packed float[<4>] rows.
fn float[<4>] mat3_mul_f4(float[<4>] r0, float[<4>] r1, float[<4>] r2, float[<4>] v) @inline
{
    float[<4>] p0 = r0 * v;
    float[<4>] p1 = r1 * v;
    float[<4>] p2 = r2 * v;
    float[<4>] res = {
        p0[0] + p0[1] + p0[2],
        p1[0] + p1[1] + p1[2],
        p2[0] + p2[1] + p2[2],
        0.0f
    };
    return res;
}

/// Cyclic Jacobi eigendecomposition of a 3x3 symmetric matrix A (stored row-major in a[9]).
/// Outputs eigenvalues in eval[3] and orthonormal eigenvectors as columns of V in vec[9].
fn void jacobi_eigen_sym3(double* a_in, double* eval, double* vec)
{
    double[9] a;
    for (int i = 0; i < 9; i++) a[i] = a_in[i];
    for (int i = 0; i < 9; i++) vec[i] = 0.0;
    vec[0] = 1.0;
    vec[4] = 1.0;
    vec[8] = 1.0;

    for (int sweep = 0; sweep < 12; sweep++)
    {
        // Find largest off-diagonal element among (0,1), (0,2), (1,2)
        int p = 0;
        int q = 1;
        double max_off = fabs_d(a[1]);
        if (fabs_d(a[2]) > max_off) { p = 0; q = 2; max_off = fabs_d(a[2]); }
        if (fabs_d(a[5]) > max_off) { p = 1; q = 2; max_off = fabs_d(a[5]); }
        if (max_off < 1.0e-12) break;

        double app = a[p * 3 + p];
        double aqq = a[q * 3 + q];
        double apq = a[p * 3 + q];

        double tau = (aqq - app) / (2.0 * apq);
        double t;
        if (tau >= 0.0)
        {
            t = 1.0 / (tau + sqrt_d(1.0 + tau * tau));
        }
        else
        {
            t = -1.0 / (-tau + sqrt_d(1.0 + tau * tau));
        }
        double c = 1.0 / sqrt_d(1.0 + t * t);
        double s = t * c;

        // Rotate matrix A
        a[p * 3 + p] = app - t * apq;
        a[q * 3 + q] = aqq + t * apq;
        a[p * 3 + q] = 0.0;
        a[q * 3 + p] = 0.0;

        int r = 3 - p - q;
        double arp = a[r * 3 + p];
        double arq = a[r * 3 + q];
        double nrp = c * arp - s * arq;
        double nrq = s * arp + c * arq;
        a[r * 3 + p] = nrp;
        a[p * 3 + r] = nrp;
        a[r * 3 + q] = nrq;
        a[q * 3 + r] = nrq;

        // Accumulate eigenvector columns of V
        for (int i = 0; i < 3; i++)
        {
            double vip = vec[i * 3 + p];
            double viq = vec[i * 3 + q];
            vec[i * 3 + p] = c * vip - s * viq;
            vec[i * 3 + q] = s * vip + c * viq;
        }
    }

    eval[0] = a[0];
    eval[1] = a[4];
    eval[2] = a[8];
}

/// Invert a 3x3 symmetric positive-definite matrix A into inv_out. Returns false if singular.
fn bool invert_sym3(double* m, double* inv_out)
{
    double c00 = m[4] * m[8] - m[5] * m[7];
    double c01 = m[5] * m[6] - m[3] * m[8];
    double c02 = m[3] * m[7] - m[4] * m[6];
    double det = m[0] * c00 + m[1] * c01 + m[2] * c02;
    if (fabs_d(det) < 1.0e-18) return false;

    double inv_det = 1.0 / det;
    inv_out[0] = c00 * inv_det;
    inv_out[1] = (m[2] * m[7] - m[1] * m[8]) * inv_det;
    inv_out[2] = (m[1] * m[5] - m[2] * m[4]) * inv_det;
    inv_out[3] = c01 * inv_det;
    inv_out[4] = (m[0] * m[8] - m[2] * m[6]) * inv_det;
    inv_out[5] = (m[2] * m[3] - m[0] * m[5]) * inv_det;
    inv_out[6] = c02 * inv_det;
    inv_out[7] = (m[1] * m[6] - m[0] * m[7]) * inv_det;
    inv_out[8] = (m[0] * m[4] - m[1] * m[3]) * inv_det;
    return true;
}

/// Solve 6x6 symmetric linear system (A + damping*I) * x = b using Cholesky LL^T factorization.
/// Returns true if positive-definite and solved cleanly.
fn bool solve_cholesky6(double* a_in, double* b, double damping, double* x_out)
{
    double[36] l;
    for (int i = 0; i < 36; i++) l[i] = 0.0;

    for (int i = 0; i < 6; i++)
    {
        for (int j = 0; j <= i; j++)
        {
            double sum = a_in[i * 6 + j];
            if (i == j) sum += damping;
            for (int k = 0; k < j; k++)
            {
                sum -= l[i * 6 + k] * l[j * 6 + k];
            }
            if (i == j)
            {
                if (sum <= 1.0e-12) return false;
                l[i * 6 + j] = sqrt_d(sum);
            }
            else
            {
                l[i * 6 + j] = sum / l[j * 6 + j];
            }
        }
    }

    // Forward substitution L * y = b
    double[6] y;
    for (int i = 0; i < 6; i++)
    {
        double sum = b[i];
        for (int k = 0; k < i; k++) sum -= l[i * 6 + k] * y[k];
        y[i] = sum / l[i * 6 + i];
    }

    // Back substitution L^T * x = y
    for (int i = 5; i >= 0; i--)
    {
        double sum = y[i];
        for (int k = i + 1; k < 6; k++) sum -= l[k * 6 + i] * x_out[k];
        x_out[i] = sum / l[i * 6 + i];
    }
    return true;
}

fn ulong mix64(ulong x) @inline
{
    x += 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}
