module arpeggiator;

import bjorklund;
import note_queue;

struct PolySynthVoice {
    float phase;
    float phase_inc;
    float env;
    float vel_gain;
    bool gate;
}

struct ArpEngine {
    PatternRing[4] lanes; // 0: arp gate, 1: accent, 2: octave-jump, 3: polyrhythmic perc
    NoteQueue queue;
    PolySynthVoice voice;
    uint step_counter;
    float sample_rate;
    uint samples_per_step;
}

// MIDI note to frequency table (A4 = 440 Hz, exact 12-TET computed via semitone ratio)
fn float midi_to_hz(char pitch) {
    // 2^(1/12) = 1.0594630943592953
    const float SEMITONE = 1.0594630943592953f;
    int delta = (int)pitch - 69;
    float f = 440.0f;
    while (delta >= 12) { f *= 2.0f; delta -= 12; }
    while (delta <= -12) { f *= 0.5f; delta += 12; }
    while (delta > 0) { f *= SEMITONE; delta--; }
    while (delta < 0) { f /= SEMITONE; delta++; }
    return f;
}

fn float poly_blep(float t, float dt) {
    if (t < dt) {
        t /= dt;
        return t + t - t * t - 1.0f;
    } else if (t > 1.0f - dt) {
        t = (t - 1.0f) / dt;
        return t * t + t + t + 1.0f;
    }
    return 0.0f;
}

fn void engine_init(ArpEngine* eng, float sample_rate, uint samples_per_step, ArpMode mode, char octaves) {
    eng.sample_rate = sample_rate;
    eng.samples_per_step = samples_per_step;
    eng.step_counter = 0;
    note_queue::queue_init(&eng.queue, mode, octaves);
    eng.voice = { .phase = 0.0f, .phase_inc = 0.0f, .env = 0.0f, .vel_gain = 0.0f, .gate = false };

    eng.lanes[0] = bjorklund::bjorklund_generate(5, 16, 0);  // Bossa arp gate
    eng.lanes[1] = bjorklund::bjorklund_generate(3, 8, 1);   // Tresillo accent
    eng.lanes[2] = bjorklund::bjorklund_generate(7, 12, 2);  // Octave shift
    eng.lanes[3] = bjorklund::bjorklund_generate(11, 24, 0); // Polyrhythmic hi-hat / perc trigger
}

fn uint engine_step(ArpEngine* eng, ulong* out_hash) {
    uint s = eng.step_counter++;
    bool trig = bjorklund::ring_at(&eng.lanes[0], s);
    bool accent = bjorklund::ring_at(&eng.lanes[1], s);
    bool oct_jump = bjorklund::ring_at(&eng.lanes[2], s);
    bool perc = bjorklund::ring_at(&eng.lanes[3], s);

    uint event_word = ((uint)trig) | (((uint)accent) << 1) | (((uint)oct_jump) << 2) | (((uint)perc) << 3);

    if (trig) {
        char pitch = 0;
        char vel = 0;
        if (note_queue::queue_next_note(&eng.queue, &pitch, &vel)) {
            if (oct_jump && pitch <= 115) pitch += 12;
            float hz = midi_to_hz(pitch);
            eng.voice.phase_inc = hz / eng.sample_rate;
            eng.voice.vel_gain = ((float)vel / 127.0f) * (accent ? 1.25f : 0.85f);
            eng.voice.gate = true;
            eng.voice.env = 1.0f;
            event_word |= ((uint)pitch << 8) | ((uint)vel << 16);
        }
    } else {
        eng.voice.gate = false;
    }

    // Synthesize samples_per_step audio samples for this step (polyBLEP saw + perc transient)
    ulong h = *out_hash;
    for (uint n = 0; n < eng.samples_per_step; n++) {
        float dt = eng.voice.phase_inc;
        float saw = 2.0f * eng.voice.phase - 1.0f - poly_blep(eng.voice.phase, dt);
        eng.voice.phase += dt;
        if (eng.voice.phase >= 1.0f) eng.voice.phase -= 1.0f;

        float sig = saw * eng.voice.env * eng.voice.vel_gain;
        if (perc && n < 24) {
            // Simple metallic click transient
            sig += ((n & 1) == 0 ? 0.18f : -0.18f) * (1.0f - (float)n / 24.0f);
        }

        eng.voice.env *= eng.voice.gate ? 0.996f : 0.985f;

        if ((n & 7) == 0) {
            int q = (int)(sig * 32768.0f);
            h ^= (ulong)((uint)q);
            h *= 1099511628211UL;
        }
    }
    *out_hash = h;
    return event_word;
}
