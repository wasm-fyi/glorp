module lut;

extern fn float sinf(float x);
extern fn float cosf(float x);
extern fn float expf(float x);
extern fn float powf(float x);

const usz LUT_SIZE = 256;
const float PI = 3.14159265358979323846f;
const float TWO_PI = 6.28318530717958647692f;

enum PulsaretShape : char
{
    SINE_HANN,
    GAUSS_COS,
    SINC_HARMONIC,
}

enum WindowShape : char
{
    RAISED_COS,
    EXP_DECAY,
    BLACKMAN,
}

struct LutBank
{
    float[LUT_SIZE + 1] pulsaret_sine;
    float[LUT_SIZE + 1] pulsaret_gauss;
    float[LUT_SIZE + 1] pulsaret_sinc;
    float[LUT_SIZE + 1] win_hann;
    float[LUT_SIZE + 1] win_exp;
    float[LUT_SIZE + 1] win_blackman;
}

fn float clampf(float x, float lo, float hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn float fabsf_c3(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn void init_lut_bank(LutBank* bank)
{
    for (usz i = 0; i <= LUT_SIZE; i++)
    {
        float u = (float)i / (float)LUT_SIZE;
        // 1. Single-cycle sine pulsaret (zero-crossing endpoints)
        bank.pulsaret_sine[i] = sinf(TWO_PI * u);

        // 2. 2-cycle cosine pulsaret centered at u=0.5 (formant-rich)
        bank.pulsaret_gauss[i] = cosf(TWO_PI * 2.0f * (u - 0.5f));

        // 3. Bandlimited 3-harmonic additive pulsaret
        float h = 0.55f * sinf(TWO_PI * u)
                + 0.30f * sinf(TWO_PI * 2.0f * u)
                + 0.15f * sinf(TWO_PI * 3.0f * u);
        bank.pulsaret_sinc[i] = h;

        // Window 1: Raised cosine (Hann)
        bank.win_hann[i] = 0.5f * (1.0f - cosf(TWO_PI * u));

        // Window 2: Asymmetric fast-attack exponential decay (percussive pulsaret)
        float attack = u < 0.08f ? (u / 0.08f) : 1.0f;
        float decay = expf(-4.5f * u);
        float edge_taper = u > 0.92f ? ((1.0f - u) / 0.08f) : 1.0f;
        bank.win_exp[i] = attack * decay * edge_taper;

        // Window 3: Blackman window (ultra-low sidelobe leakage)
        bank.win_blackman[i] = 0.42f - 0.5f * cosf(TWO_PI * u) + 0.08f * cosf(2.0f * TWO_PI * u);
    }
    // Enforce exact zero endpoints so silent-interval transitions never click
    bank.win_hann[0] = 0.0f;
    bank.win_hann[LUT_SIZE] = 0.0f;
    bank.win_exp[0] = 0.0f;
    bank.win_exp[LUT_SIZE] = 0.0f;
    bank.win_blackman[0] = 0.0f;
    bank.win_blackman[LUT_SIZE] = 0.0f;
}

fn float sample_lut(float[LUT_SIZE + 1]* table, float u) @inline
{
    float pos = clampf(u, 0.0f, 1.0f) * (float)LUT_SIZE;
    usz idx = (usz)pos;
    if (idx >= LUT_SIZE) idx = LUT_SIZE - 1;
    float frac = pos - (float)idx;
    float a = (*table)[idx];
    float b = (*table)[idx + 1];
    return a + (b - a) * frac;
}
