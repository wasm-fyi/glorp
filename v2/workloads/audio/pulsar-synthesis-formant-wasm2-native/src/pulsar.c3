module pulsar;

import lut;

struct PulsarVoice
{
    float sample_rate;
    float fund_phase;
    float fund_inc;
    float formant_hz;
    float duty_ratio;
    uint pulse_counter;
    uint burst_on;
    uint burst_off;
    uint mask_lfsr;
    uint stochastic_thresh; // 0..255 (255 = always fire)
    bool pulse_active;
    lut::PulsaretShape p_shape;
    lut::WindowShape w_shape;
    float dc_x1;
    float dc_y1;
    ulong pulses_fired;
    ulong pulses_masked;
}

fn void init_voice(PulsarVoice* v, float sr)
{
    v.sample_rate = sr;
    v.fund_phase = 0.0f;
    v.fund_inc = 110.0f / sr;
    v.formant_hz = 650.0f;
    v.duty_ratio = 110.0f / 650.0f;
    v.pulse_counter = 0;
    v.burst_on = 4;
    v.burst_off = 0;
    v.mask_lfsr = 0xACE1CAFEu;
    v.stochastic_thresh = 255;
    v.pulse_active = true;
    v.p_shape = lut::PulsaretShape.SINE_HANN;
    v.w_shape = lut::WindowShape.RAISED_COS;
    v.dc_x1 = 0.0f;
    v.dc_y1 = 0.0f;
    v.pulses_fired = 0;
    v.pulses_masked = 0;
}

fn void set_params(PulsarVoice* v, float fund_hz, float formant_hz) @inline
{
    float f0 = lut::clampf(fund_hz, 4.0f, v.sample_rate * 0.40f);
    float ff = lut::clampf(formant_hz, 40.0f, v.sample_rate * 0.45f);
    v.fund_inc = f0 / v.sample_rate;
    v.formant_hz = ff;
    // Duty ratio d = p / w = f0 / ff; clamped to <= 1.0 when fundamental exceeds formant
    v.duty_ratio = lut::clampf(f0 / ff, 0.01f, 1.0f);
}

fn void set_masking(PulsarVoice* v, uint burst_on, uint burst_off, uint stoch_prob_byte)
{
    v.burst_on = burst_on == 0 ? 1 : burst_on;
    v.burst_off = burst_off;
    v.stochastic_thresh = stoch_prob_byte & 0xFFu;
}

fn bool evaluate_next_pulse(PulsarVoice* v) @inline
{
    uint period = v.burst_on + v.burst_off;
    uint slot = v.pulse_counter % period;
    v.pulse_counter++;

    if (slot >= v.burst_on)
    {
        v.pulses_masked++;
        return false;
    }

    // 32-bit Galois LFSR for deterministic stochastic pulse masking
    uint lsb = v.mask_lfsr & 1u;
    v.mask_lfsr >>= 1;
    if (lsb != 0u) v.mask_lfsr ^= 0xD0000001u;

    if ((v.mask_lfsr & 0xFFu) > v.stochastic_thresh)
    {
        v.pulses_masked++;
        return false;
    }

    v.pulses_fired++;
    return true;
}

fn float step_raw(PulsarVoice* v, lut::LutBank* bank) @inline
{
    float out = 0.0f;
    if (v.pulse_active && v.fund_phase < v.duty_ratio)
    {
        // Local normalized pulsaret phase u in [0, 1)
        float u = v.fund_phase / v.duty_ratio;
        float wave = 0.0f;
        switch (v.p_shape)
        {
            case lut::PulsaretShape.SINE_HANN:
                wave = lut::sample_lut(&bank.pulsaret_sine, u);
            case lut::PulsaretShape.GAUSS_COS:
                wave = lut::sample_lut(&bank.pulsaret_gauss, u);
            case lut::PulsaretShape.SINC_HARMONIC:
                wave = lut::sample_lut(&bank.pulsaret_sinc, u);
        }
        float win = 0.0f;
        switch (v.w_shape)
        {
            case lut::WindowShape.RAISED_COS:
                win = lut::sample_lut(&bank.win_hann, u);
            case lut::WindowShape.EXP_DECAY:
                win = lut::sample_lut(&bank.win_exp, u);
            case lut::WindowShape.BLACKMAN:
                win = lut::sample_lut(&bank.win_blackman, u);
        }
        out = wave * win;
    }

    v.fund_phase += v.fund_inc;
    if (v.fund_phase >= 1.0f)
    {
        v.fund_phase -= 1.0f;
        v.pulse_active = evaluate_next_pulse(v);
    }
    return out;
}

fn float step_dc_blocked(PulsarVoice* v, lut::LutBank* bank) @inline
{
    float x = step_raw(v, bank);
    // 1-pole DC blocker: y[n] = x[n] - x[n-1] + 0.995 * y[n-1]
    float y = x - v.dc_x1 + 0.995f * v.dc_y1;
    v.dc_x1 = x;
    v.dc_y1 = y;
    return y;
}
