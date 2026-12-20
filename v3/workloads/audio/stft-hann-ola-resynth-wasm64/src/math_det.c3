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
    // Range reduce to [-pi, pi]
    long k = (long)(x / TWO_PI_D);
    x -= (double)k * TWO_PI_D;
    if (x > PI_D) x -= TWO_PI_D;
    if (x < -PI_D) x += TWO_PI_D;

    double sign = 1.0;
    if (x > PI_D * 0.5)
    {
        x = PI_D - x;
    }
    else if (x < -PI_D * 0.5)
    {
        x = -PI_D - x;
    }

    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 9; i++)
    {
        term *= -x2 / (double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sign * sum;
}

fn double cos_d(double x) @inline
{
    return sin_d(x + PI_D * 0.5);
}

fn float sin_f(float x) @inline
{
    return (float)sin_d((double)x);
}

fn float cos_f(float x) @inline
{
    return (float)cos_d((double)x);
}

fn float sqrt_f(float x)
{
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 8; i++)
    {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn float exp_f(float x)
{
    if (x > 20.0f) return 485165195.0f;
    if (x < -20.0f) return 0.0f;
    const double LN2 = 0.69314718055994530942;
    int k = (int)(x / (float)LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    double r = (double)x - (double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 12; i++)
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
    return (float)(sum * scale);
}

fn long round_i64(float x) @inline
{
    return x >= 0.0f ? (long)(x + 0.5f) : (long)(x - 0.5f);
}
