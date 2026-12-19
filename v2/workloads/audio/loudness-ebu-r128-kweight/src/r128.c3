module r128;

const int CHANNELS = 5; // L, R, C, Ls, Rs
const int HOP_SAMPLES = 4800; // 100 ms @ 48 kHz
const int MOMENTARY_BLOCKS = 4; // 400 ms sliding window
const int SHORTTERM_BLOCKS = 30; // 3.0 s sliding window
const int MAX_INTEGRATED_BLOCKS = 64;

// ITU-R BS.1770-4 Stage 1 (pre-filter high-shelf) & Stage 2 (RLB high-pass) @ 48 kHz
const double S1_B0 = 1.53512485958697;
const double S1_B1 = -2.69169618940638;
const double S1_B2 = 1.19839281085285;
const double S1_A1 = -1.69065929318241;
const double S1_A2 = 0.73248077421585;

const double S2_B0 = 1.0;
const double S2_B1 = -2.0;
const double S2_B2 = 1.0;
const double S2_A1 = -1.99004745483398;
const double S2_A2 = 0.99007225036621;

// Channel loudness weights G_i: L=1.0, R=1.0, C=1.0, Ls=1.412537545 (+1.5dB), Rs=1.412537545
const double[CHANNELS] CHAN_WEIGHTS = { 1.0, 1.0, 1.0, 1.412537545, 1.412537545 };

struct BiquadState
{
    double z1;
    double z2;
}

struct LufsPair
{
    double momentary;
    double short_term;
}

struct IntegratedStats
{
    double integrated_lufs;
    double lra_db;
    double peak_dbfs;
}

struct R128Meter
{
    BiquadState[CHANNELS] stage1;
    BiquadState[CHANNELS] stage2;
    double[MOMENTARY_BLOCKS] mom_ring;
    double[SHORTTERM_BLOCKS] st_ring;
    double[MAX_INTEGRATED_BLOCKS] block_loudness;
    int mom_pos;
    int st_pos;
    int total_blocks;
    double max_abs_sample;
}

// Pure IEEE-754 log10(x) for x > 0 (zero host imports)
fn double log10_pure(double x)
{
    if (x <= 1e-12) return -12.0;
    int exp2 = 0;
    while (x >= 2.0)
    {
        x *= 0.5;
        exp2 += 1;
    }
    while (x < 1.0)
    {
        x *= 2.0;
        exp2 -= 1;
    }
    // Now x in [1, 2). Use atanh series: ln(x) = 2 * (y + y^3/3 + y^5/5 + y^7/7 + y^9/9), y = (x-1)/(x+1)
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double lnx = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
    const double LN2 = 0.69314718055994530942;
    const double INV_LN10 = 0.43429448190325182765;
    return (lnx + (double)exp2 * LN2) * INV_LN10;
}

fn double energy_to_lufs(double z_sum)
{
    if (z_sum <= 1e-12) return -120.0;
    return -0.691 + 10.0 * log10_pure(z_sum);
}

fn double lufs_to_energy(double lufs)
{
    // Invert L = -0.691 + 10*log10(z) using exp10 approximation via exp2/exp
    double p = (lufs + 0.691) * 0.1 * 2.30258509299404568402;
    // exp(p) via range reduction by ln(2)
    const double INV_LN2 = 1.44269504088896340736;
    const double LN2 = 0.69314718055994530942;
    int k = (int)(p * INV_LN2);
    if (p < 0.0) k -= 1;
    double r = p - (double)k * LN2;
    double er = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))));
    double scale = 1.0;
    while (k > 0) { scale *= 2.0; k -= 1; }
    while (k < 0) { scale *= 0.5; k += 1; }
    return er * scale;
}

fn void meter_init(R128Meter* m)
{
    *m = {};
}

fn double biquad_df2t(BiquadState* st, double x, double b0, double b1, double b2, double a1, double a2) @inline
{
    double y = b0 * x + st.z1;
    st.z1 = b1 * x - a1 * y + st.z2;
    st.z2 = b2 * x - a2 * y;
    return y;
}

// Process one 100ms block (4800 samples x 5 channels) and return (Momentary, Short-Term) LUFS.
fn LufsPair process_100ms_block(R128Meter* m, float* interleaved_5ch) @noinline
{
    double[CHANNELS] ch_sq = { 0.0, 0.0, 0.0, 0.0, 0.0 };

    for (int n = 0; n < HOP_SAMPLES; n++)
    {
        int base = n * CHANNELS;
        for (int ch = 0; ch < CHANNELS; ch++)
        {
            double x = (double)interleaved_5ch[base + ch];
            double ax = x < 0.0 ? -x : x;
            if (ax > m.max_abs_sample) m.max_abs_sample = ax;

            double s1 = biquad_df2t(&m.stage1[ch], x, S1_B0, S1_B1, S1_B2, S1_A1, S1_A2);
            double s2 = biquad_df2t(&m.stage2[ch], s1, S2_B0, S2_B1, S2_B2, S2_A1, S2_A2);
            ch_sq[ch] += s2 * s2;
        }
    }

    double inv_n = 1.0 / (double)HOP_SAMPLES;
    double weighted_energy = 0.0;
    for (int ch = 0; ch < CHANNELS; ch++)
    {
        weighted_energy += CHAN_WEIGHTS[ch] * (ch_sq[ch] * inv_n);
    }

    m.mom_ring[m.mom_pos] = weighted_energy;
    m.mom_pos = (m.mom_pos + 1) % MOMENTARY_BLOCKS;

    m.st_ring[m.st_pos] = weighted_energy;
    m.st_pos = (m.st_pos + 1) % SHORTTERM_BLOCKS;

    int filled_mom = m.total_blocks + 1 < MOMENTARY_BLOCKS ? m.total_blocks + 1 : MOMENTARY_BLOCKS;
    double mom_sum = 0.0;
    for (int i = 0; i < filled_mom; i++) mom_sum += m.mom_ring[i];
    double mom_avg = mom_sum / (double)filled_mom;

    int filled_st = m.total_blocks + 1 < SHORTTERM_BLOCKS ? m.total_blocks + 1 : SHORTTERM_BLOCKS;
    double st_sum = 0.0;
    for (int i = 0; i < filled_st; i++) st_sum += m.st_ring[i];
    double st_avg = st_sum / (double)filled_st;

    // Record 400ms gating block energy once at least 400ms (4 blocks) have elapsed
    if (m.total_blocks >= 3 && m.total_blocks < MAX_INTEGRATED_BLOCKS)
    {
        m.block_loudness[m.total_blocks - 3] = mom_avg;
    }
    m.total_blocks += 1;

    return { energy_to_lufs(mom_avg), energy_to_lufs(st_avg) };
}

// Compute two-stage EBU R128 gated integrated loudness (-70 LUFS abs gate, -10 LU rel gate) + LRA.
fn IntegratedStats compute_integrated(R128Meter* m) @noinline
{
    int count = m.total_blocks - 3;
    if (count <= 0) return { -70.0, 0.0, -96.0 };

    // Stage 1: Absolute gate at -70 LUFS
    double abs_thresh = lufs_to_energy(-70.0);
    double sum1 = 0.0;
    int cnt1 = 0;
    for (int i = 0; i < count; i++)
    {
        if (m.block_loudness[i] > abs_thresh)
        {
            sum1 += m.block_loudness[i];
            cnt1 += 1;
        }
    }
    if (cnt1 == 0) return { -70.0, 0.0, -96.0 };

    double ungated_lufs = energy_to_lufs(sum1 / (double)cnt1);
    double rel_thresh = lufs_to_energy(ungated_lufs - 10.0);

    // Stage 2: Relative gate at (ungated - 10 LU)
    double sum2 = 0.0;
    int cnt2 = 0;
    double min_l = 100.0;
    double max_l = -100.0;
    for (int i = 0; i < count; i++)
    {
        double e = m.block_loudness[i];
        if (e > abs_thresh && e > rel_thresh)
        {
            sum2 += e;
            cnt2 += 1;
            double lu = energy_to_lufs(e);
            if (lu < min_l) min_l = lu;
            if (lu > max_l) max_l = lu;
        }
    }

    double integ = cnt2 > 0 ? energy_to_lufs(sum2 / (double)cnt2) : -70.0;
    double peak_db = 20.0 * log10_pure(m.max_abs_sample);
    return { integ, max_l - min_l, peak_db };
}
