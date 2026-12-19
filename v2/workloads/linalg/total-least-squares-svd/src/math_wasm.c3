module math_wasm;

fn double fabs_pure(double x) @inline
{
    return x < 0.0 ? -x : x;
}

fn double sqrt_pure(double x)
{
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++)
    {
        g = 0.5 * (g + x / g);
    }
    return g;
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
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.0416666666666667 + x2 * (-0.0013888888888889 + x2 * (0.0000248015873016 - x2 * 0.0000002755731922)))));
}

fn double sin_pure(double x) @inline
{
    return cos_pure(x - 1.5707963267948966);
}

fn double ln_pure(double x)
{
    if (x <= 1e-15) return -34.5;
    int exp2 = 0;
    while (x >= 2.0) { x *= 0.5; exp2 += 1; }
    while (x < 1.0)  { x *= 2.0; exp2 -= 1; }
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double s = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
    const double LN2 = 0.69314718055994530942;
    return s + (double)exp2 * LN2;
}

fn long round_i64(double x) @inline
{
    return x >= 0.0 ? (long)(x + 0.5) : (long)(x - 0.5);
}

fn ulong splitmix64(ulong* state) @inline
{
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double rng_uniform(ulong* state) @inline
{
    ulong z = splitmix64(state);
    return (double)(z >> 11) * (1.0 / (double)(1UL << 53));
}
