module dx7;
import algos;
import math_det;

const float SAMPLE_RATE = 48000.0f;
const usz NUM_VOICES = 4; // 4 polyphonic voices processed in parallel via float[<4>] SIMD128

struct OpParams
{
    float freq_ratio;     // e.g. 1.0, 2.0, 14.0
    float detune_hz;      // small fixed detune offset
    float output_level;   // 0..99 mapped to modulation index / carrier amplitude
    float vel_sens;       // 0.0 .. 1.0
    // 4-stage DX7-style EG rates & target levels (normalized 0.0..1.0)
    float[4] eg_rate;     // phase increment per sample in stage 0..3
    float[4] eg_level;    // target levels L1, L2, L3 (sustain), L4 (release)
}

struct Patch
{
    uint algo_idx;        // 0..31
    float feedback_gain;  // 0.0 .. 0.85 (DX7 feedback 0..7)
    float lfo_rate_hz;
    float lfo_pmd;        // pitch modulation depth in semitone fraction
    OpParams[6] ops;
}

// SoA layout across 4 polyphonic voices for zero-gather SIMD128 processing
struct VoiceBank4
{
    float[<4>][6] phase;       // turns [0, 1)
    float[<4>][6] phase_inc;   // turns per sample
    float[<4>][6] eg_val;      // current EG level [0..1]
    uint[4][6] eg_stage;       // 0=A, 1=D1, 2=D2/Sustain, 3=Release, 4=Done
    float[<4>][6] op_gain;     // output_level * velocity scaling
    float[<4>][6] out_curr;
    float[<4>] fb_prev1;
    float[<4>] fb_prev2;
    float[<4>] gate_active;    // 1.0 if key down, 0.0 if released
    float lfo_phase;
}

fn void reset_voices(VoiceBank4* vb)
{
    float[<4>] zero = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (usz op = 0; op < 6; op++)
    {
        vb.phase[op] = zero;
        vb.phase_inc[op] = zero;
        vb.eg_val[op] = zero;
        vb.op_gain[op] = zero;
        vb.out_curr[op] = zero;
        for (usz v = 0; v < 4; v++)
        {
            vb.eg_stage[op][v] = 4;
        }
    }
    vb.fb_prev1 = zero;
    vb.fb_prev2 = zero;
    vb.gate_active = zero;
    vb.lfo_phase = 0.0f;
}

fn float midi_to_hz(uint note)
{
    double semis = ((double)note - 69.0) / 12.0;
    return (float)(440.0 * math_det::pow2_d(semis));
}

fn void trigger_note(VoiceBank4* vb, Patch* p, usz voice, uint midi_note, float velocity)
{
    float base_hz = midi_to_hz(midi_note);
    vb.gate_active[voice] = 1.0f;
    vb.fb_prev1[voice] = 0.0f;
    vb.fb_prev2[voice] = 0.0f;

    for (usz op = 0; op < 6; op++)
    {
        OpParams* prm = &p.ops[op];
        float f = base_hz * prm.freq_ratio + prm.detune_hz;
        vb.phase[op][voice] = 0.0f;
        vb.phase_inc[op][voice] = f / SAMPLE_RATE;
        vb.eg_val[op][voice] = 0.0f;
        vb.eg_stage[op][voice] = 0;
        float vscale = (1.0f - prm.vel_sens) + prm.vel_sens * velocity;
        vb.op_gain[op][voice] = prm.output_level * vscale;
    }
}

fn void release_note(VoiceBank4* vb, usz voice)
{
    vb.gate_active[voice] = 0.0f;
    for (usz op = 0; op < 6; op++)
    {
        if (vb.eg_stage[op][voice] < 3)
        {
            vb.eg_stage[op][voice] = 3;
        }
    }
}

fn void step_eg_simd4(VoiceBank4* vb, Patch* p, usz op) @inline
{
    OpParams* prm = &p.ops[op];
    float[<4>] targets;
    float[<4>] rates;
    for (usz v = 0; v < 4; v++)
    {
        uint st = vb.eg_stage[op][v];
        if (st >= 4)
        {
            targets[v] = 0.0f;
            rates[v] = 0.0f;
        }
        else
        {
            targets[v] = prm.eg_level[st];
            rates[v] = prm.eg_rate[st];
        }
    }

    float[<4>] cur = vb.eg_val[op];
    float[<4>] diff = targets - cur;
    float[<4>] next = cur + diff * rates;

    // Advance stages deterministically when reaching target (or holding sustain at stage 2)
    for (usz v = 0; v < 4; v++)
    {
        uint st = vb.eg_stage[op][v];
        if (st < 2)
        {
            if (math_det::fabs_f(targets[v] - next[v]) < 0.002f)
            {
                next[v] = targets[v];
                vb.eg_stage[op][v] = st + 1;
            }
        }
        else if (st == 2)
        {
            // Hold at sustain level L3 while gate_active == 1.0
            if (vb.gate_active[v] < 0.5f)
            {
                vb.eg_stage[op][v] = 3;
            }
        }
        else if (st == 3)
        {
            if (next[v] < 0.0005f)
            {
                next[v] = 0.0f;
                vb.eg_stage[op][v] = 4;
            }
        }
    }
    vb.eg_val[op] = next;
}

/// Render `num_samples` of 4-voice polyphonic 6-op DX7 FM audio into `out_buf`.
fn void render_block(VoiceBank4* vb, Patch* p, float* out_buf, usz num_samples)
{
    algos::AlgoSpec spec = algos::DX7_ALGOS[p.algo_idx & 31];
    float lfo_inc = p.lfo_rate_hz / SAMPLE_RATE;
    float[<4>] fb_gain = { p.feedback_gain, p.feedback_gain, p.feedback_gain, p.feedback_gain };
    float[<4>] half = { 0.5f, 0.5f, 0.5f, 0.5f };

    for (usz n = 0; n < num_samples; n++)
    {
        // Global LFO pitch modulation (turns)
        vb.lfo_phase += lfo_inc;
        if (vb.lfo_phase >= 1.0f) vb.lfo_phase -= 1.0f;
        float lfo_s = (float)math_det::sin_d(math_det::TWO_PI_D * (double)vb.lfo_phase);
        float pmod = 1.0f + p.lfo_pmd * lfo_s;
        float[<4>] v_pmod = { pmod, pmod, pmod, pmod };

        float[<4>] mix = { 0.0f, 0.0f, 0.0f, 0.0f };

        // Evaluate operators OP6 (5) down to OP1 (0)
        for (int op = 5; op >= 0; op--)
        {
            step_eg_simd4(vb, p, (usz)op);

            // Advance carrier/modulator phase and wrap [0, 1)
            float[<4>] ph = vb.phase[op] + vb.phase_inc[op] * v_pmod;
            for (usz v = 0; v < 4; v++)
            {
                if (ph[v] >= 1.0f) ph[v] -= 1.0f;
            }
            vb.phase[op] = ph;

            // Accumulate phase modulation from upstream operators in this algorithm
            float[<4>] pm = { 0.0f, 0.0f, 0.0f, 0.0f };
            char mask = spec.mod_mask[op];
            for (usz src = (usz)(op + 1); src < 6; src++)
            {
                if ((mask & (1 << src)) != 0)
                {
                    pm += vb.out_curr[src];
                }
            }

            // Self/loop feedback on designated operator (2-sample averaged for stability)
            if ((uint)op == (uint)spec.fb_dst)
            {
                pm += (vb.fb_prev1 + vb.fb_prev2) * half * fb_gain;
            }

            // Phase modulation in turns (PM index scaled by 1/(2*pi) turns)
            float[<4>] raw_wave = math_det::sin_turns_simd4(ph + pm);
            // Perceptual exponential envelope shaping: eg^2 * op_gain
            float[<4>] env = vb.eg_val[op];
            float[<4>] op_out = raw_wave * (env * env) * vb.op_gain[op];
            vb.out_curr[op] = op_out;

            if ((uint)op == (uint)spec.fb_src)
            {
                vb.fb_prev2 = vb.fb_prev1;
                vb.fb_prev1 = op_out;
            }

            if ((spec.carrier_mask & (1 << op)) != 0)
            {
                mix += op_out;
            }
        }

        // Sum 4 polyphonic voices to mono output with soft headroom scaling
        out_buf[n] = (mix[0] + mix[1] + mix[2] + mix[3]) * 0.25f;
    }
}
