module math_det;

const double PI_D = 3.14159265358979323846;
const double TWO_PI_D = 6.28318530717958647692;
const float PI_F = 3.14159265358979323846f;
const float TWO_PI_F = 6.28318530717958647692f;

fn float fabs_f(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn double sin_d(double x)
{
    long k = (long)(x / TWO_PI_D);
    x -= (double)k * TWO_PI_D;
    if (x > PI_D) x -= TWO_PI_D;
    if (x < -PI_D) x += TWO_PI_D;
    if (x > PI_D * 0.5) { x = PI_D - x; }
    else if (x < -PI_D * 0.5) { x = -PI_D - x; }
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 9; i++)
    {
        term *= -x2 / (double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

fn double pow2_d(double x)
{
    // 2^x = e^(x * ln 2)
    const double LN2 = 0.69314718055994530942;
    double ax = x * LN2;
    if (ax > 30.0) return 1073741824.0;
    if (ax < -40.0) return 0.0;
    int k = (int)(x + (x >= 0.0 ? 0.5 : -0.5));
    double r = (x - (double)k) * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 14; i++)
    {
        term *= r / (double)i;
        sum += term;
    }
    double scale = 1.0;
    if (k > 0)
    {
        for (int i = 0; i < k; i++) scale *= 2.0;
    }
    else if (k < 0)
    {
        for (int i = 0; i < -k; i++) scale *= 0.5;
    }
    return sum * scale;
}

/// 4-lane SIMD128 fast polynomial sine for normalized phase `p` in cycles [0, 1) (wraps arbitrarily).
/// Uses Bhaskara/Chebyshev-style 5th-order odd minimax approximation on [-0.5, 0.5] after wrap.
fn float[<4>] sin_turns_simd4(float[<4>] turns) @inline
{
    // Wrap turns to [-0.5, 0.5]
    float[<4>] one = { 1.0f, 1.0f, 1.0f, 1.0f };
    // floor(turns + 0.5) using signed trunc + adjustment for negatives
    float[<4>] t = turns - { (float)(int)turns[0], (float)(int)turns[1], (float)(int)turns[2], (float)(int)turns[3] };
    for (int lane = 0; lane < 4; lane++)
    {
        float v = t[lane];
        if (v > 0.5f) v -= 1.0f;
        if (v < -0.5f) v += 1.0f;
        // Fold [-0.5, 0.5] into [-0.25, 0.25]
        if (v > 0.25f) { v = 0.5f - v; }
        else if (v < -0.25f) { v = -0.5f - v; }
        t[lane] = v;
    }
    // Convert quarter-turns [-0.25, 0.25] to radians [-pi/2, pi/2]
    float[<4>] two_pi = { TWO_PI_F, TWO_PI_F, TWO_PI_F, TWO_PI_F };
    float[<4>] x = t * two_pi;
    float[<4>] x2 = x * x;
    // 7th-order minimax/Taylor polynomial for sin(x) on [-pi/2, pi/2]
    float[<4>] c3 = { -0.16666667f, -0.16666667f, -0.16666667f, -0.16666667f };
    float[<4>] c5 = {  0.00833333f,  0.00833333f,  0.00833333f,  0.00833333f };
    float[<4>] c7 = { -0.00019841f, -0.00019841f, -0.00019841f, -0.00019841f };
    float[<4>] poly = one + x2 * (c3 + x2 * (c5 + x2 * c7));
    return x * poly;
}

fn long round_i64(float x) @inline
{
    return x >= 0.0f ? (long)(x + 0.5f) : (long)(x - 0.5f);
}
