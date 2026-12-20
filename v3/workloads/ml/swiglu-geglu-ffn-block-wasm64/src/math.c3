module mlmath;

// Pure IEEE-754 expf approximation via range reduction x = k*ln(2) + r
fn float exp_f32(float x)
{
    if (x > 20.0f) return 485165195.0f;
    if (x < -20.0f) return 0.0f;

    const float INV_LN2 = 1.4426950408889634f;
    const float LN2_HI  = 0.693145751953125f;
    const float LN2_LO  = 1.4286068203094172e-6f;

    float kf = (float)(int)(x * INV_LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    int k = (int)kf;
    float r = (x - kf * LN2_HI) - kf * LN2_LO;

    // 5th-degree Taylor polynomial on [-ln2/2, ln2/2]
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * 0.008333334f))));

    // Multiply by 2^k using IEEE-754 exponent bit manipulation
    int exp_bits = (k + 127) << 23;
    float pow2k = *(float*)&exp_bits;
    return p * pow2k;
}

fn float sqrt_f32(float x)
{
    if (x <= 0.0f) return 0.0f;
    // Fast initial estimate + 3 Newton-Raphson iterations (bit-exact IEEE-754 ops)
    int i = *(int*)&x;
    i = 0x1fbd1df5 + (i >> 1);
    float y = *(float*)&i;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

fn float silu_f32(float x) @inline
{
    return x / (1.0f + exp_f32(-x));
}

fn float tanh_f32(float x) @inline
{
    if (x > 9.0f) return 1.0f;
    if (x < -9.0f) return -1.0f;
    float e2 = exp_f32(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
}

fn float gelu_tanh_f32(float x) @inline
{
    const float SQRT_2_OVER_PI = 0.7978845608028654f;
    const float COEFF = 0.044715f;
    float inner = SQRT_2_OVER_PI * (x + COEFF * x * x * x);
    return 0.5f * x * (1.0f + tanh_f32(inner));
}
