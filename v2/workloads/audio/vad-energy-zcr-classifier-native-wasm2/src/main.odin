package main

@(private)
fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
    return (h ~ v) * 0x0000_0100_0000_01b3
}

@(private)
splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
    state^ += 0x9e37_79b9_7f4a_7c15
    z := state^
    z = (z ~ (z >> 30)) * 0xbf58_476d_1ce4_e5b9
    z = (z ~ (z >> 27)) * 0x94d0_49bb_1331_11eb
    return z ~ (z >> 31)
}

@(private)
rand_bipolar :: proc "contextless" (rng: ^u64) -> f32 {
    r := splitmix64(rng)
    bits := i32(u32(r >> 32))
    return f32(bits) * (1.0 / 2147483648.0)
}

// Fast periodic triangle/sine-like wave in [-1, 1] using phase in [0, 1)
@(private)
pseudo_sine :: proc "contextless" (phase: f32) -> f32 {
    p := phase - f32(i32(phase))
    if p < 0.0 {
        p += 1.0
    }
    // Bhaskara/parabolic sine approximation on [0, 1): error < 0.0011, zero libc deps
    x := p * 2.0 - 1.0 // [-1, 1] corresponding to [-pi, pi]
    ax := x < 0.0 ? -x : x
    return -4.0 * x * (1.0 - ax)
}

@(private)
quantize_q16 :: proc "contextless" (x: f32) -> u64 {
    c := x
    if c < -32767.0 {
        c = -32767.0
    } else if c > 32767.0 {
        c = 32767.0
    }
    return u64(u32(i32(c * 65536.0)))
}

@(private)
fill_noise_frame :: proc "contextless" (buf: []f32, rng: ^u64, noise_amp: f32) {
    for i in 0 ..< len(buf) {
        buf[i] = noise_amp * rand_bipolar(rng)
    }
}

@(private)
fill_voiced_frame :: proc "contextless" (buf: []f32, rng: ^u64, frame_idx: u32, amp: f32, noise_amp: f32) {
    // 135 Hz glottal fundamental + 540 Hz & 1200 Hz vocal formants @ 16 kHz
    sr: f32 = 16000.0
    base_n := frame_idx * FRAME_LEN
    for i in 0 ..< len(buf) {
        t := f32(base_n + u32(i)) / sr
        f0 := pseudo_sine(135.0 * t)
        f1 := pseudo_sine(540.0 * t)
        f2 := pseudo_sine(1200.0 * t)
        voice := amp * (0.55 * f0 + 0.30 * f1 + 0.15 * f2)
        buf[i] = voice + noise_amp * rand_bipolar(rng)
    }
}

@(private)
fill_fricative_frame :: proc "contextless" (buf: []f32, rng: ^u64, amp: f32, noise_amp: f32) {
    // High-pass differentiated noise simulates /s/ /sh/ unvoiced fricative
    prev: f32 = 0.0
    for i in 0 ..< len(buf) {
        n := rand_bipolar(rng)
        hp := (n - prev) * 0.7
        prev = n
        buf[i] = amp * hp + noise_amp * rand_bipolar(rng)
    }
}

@(private)
run_kat :: proc "contextless" (hash_io: ^u64) -> u64 {
    v: Vad_Detector
    frame: [FRAME_LEN]f32
    rng: u64 = 0x5641_445F_4B41_5431

    // 1. Stationary noise only -> zero speech detections
    vad_init(&v, 0.002, 2, 6)
    for _ in 0 ..< 16 {
        fill_noise_frame(frame[:], &rng, 0.025)
        _ = vad_process_frame(&v, frame[:])
    }
    if v.speech_frames != 0 {
        return 1
    }

    // 2. Single-frame impulsive click -> rejected by onset=2 hysteresis
    fill_voiced_frame(frame[:], &rng, 0, 0.55, 0.01)
    _ = vad_process_frame(&v, frame[:])
    fill_noise_frame(frame[:], &rng, 0.025)
    _ = vad_process_frame(&v, frame[:])
    if v.speech_frames != 0 || v.clicks_rejected != 1 {
        return 2
    }

    // 3. Sustained voiced phrase (10 frames) + trailing silence -> hangover holds for 6 frames
    for f in 0 ..< 10 {
        fill_voiced_frame(frame[:], &rng, u32(f), 0.45, 0.02)
        _ = vad_process_frame(&v, frame[:])
    }
    // 10 frames speech (onset takes 2 frames: frames 0=ONSET, 1..9=SPEECH -> 9 speech frames)
    for _ in 0 ..< 8 {
        fill_noise_frame(frame[:], &rng, 0.02)
        _ = vad_process_frame(&v, frame[:])
    }
    if v.hangover_used != 6 || v.state != .SILENCE {
        return 3
    }

    // 4. Unvoiced fricative burst (high ZCR + moderate energy)
    vad_init(&v, 0.0005, 2, 4)
    for _ in 0 ..< 6 {
        fill_fricative_frame(frame[:], &rng, 0.14, 0.01)
        _ = vad_process_frame(&v, frame[:])
    }
    if v.speech_frames < 4 {
        return 4
    }

    h := hash_io^
    h = fnv1a_u64(h, u64(v.speech_frames))
    h = fnv1a_u64(h, quantize_q16(v.noise_floor))
    hash_io^ = h
    return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
    h: u64 = 0xcbf2_9ce4_8422_2325
    err := run_kat(&h)
    if err != 0 {
        return 0xDEAD_BEEF_CAFE_0010 + err
    }

    v: Vad_Detector
    vad_init(&v, 0.001, 2, 8)
    frame: [FRAME_LEN]f32
    rng: u64 = 0x5641_445F_4D41_494E

    NUM_FRAMES :: 128
    for f in 0 ..< NUM_FRAMES {
        if f < 20 {
            // Leading mic room tone
            fill_noise_frame(frame[:], &rng, 0.03)
        } else if f < 44 {
            // Phrase 1: voiced speech with brief inter-word pause at frames 32..34
            if f >= 32 && f <= 34 {
                fill_noise_frame(frame[:], &rng, 0.03)
            } else {
                fill_voiced_frame(frame[:], &rng, u32(f), 0.42, 0.03)
            }
        } else if f < 64 {
            // Unvoiced fricative ending + silence + 1-frame keyboard click at f=56
            if f < 48 {
                fill_fricative_frame(frame[:], &rng, 0.18, 0.03)
            } else if f == 56 {
                fill_voiced_frame(frame[:], &rng, u32(f), 0.45, 0.03)
            } else {
                fill_noise_frame(frame[:], &rng, 0.03)
            }
        } else if f < 100 {
            // Phrase 2 in elevated ambient noise (fan turns on)
            if f >= 78 && f <= 81 {
                fill_fricative_frame(frame[:], &rng, 0.22, 0.055)
            } else {
                fill_voiced_frame(frame[:], &rng, u32(f), 0.48, 0.055)
            }
        } else {
            // Trailing silence -> hangover decay to SILENCE
            fill_noise_frame(frame[:], &rng, 0.05)
        }

        feat := vad_process_frame(&v, frame[:])
        h = fnv1a_u64(h, u64(feat.state))
        h = fnv1a_u64(h, feat.is_speech ? 1 : 0)
        h = fnv1a_u64(h, feat.raw_active ? 1 : 0)
        h = fnv1a_u64(h, quantize_q16(feat.energy))
        h = fnv1a_u64(h, quantize_q16(feat.zcr_norm))
        h = fnv1a_u64(h, quantize_q16(feat.voicing_r1))
        h = fnv1a_u64(h, quantize_q16(v.noise_floor))
    }

    h = fnv1a_u64(h, u64(v.speech_frames))
    h = fnv1a_u64(h, u64(v.hangover_used))
    h = fnv1a_u64(h, u64(v.clicks_rejected))
    return h
}
