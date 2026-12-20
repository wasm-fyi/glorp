package main

FRAME_LEN :: 160
HIST_LEN  :: 16

Vad_State :: enum u32 {
    SILENCE         = 0,
    ONSET_CANDIDATE = 1,
    SPEECH          = 2,
    HANGOVER        = 3,
}

Frame_Features :: struct {
    energy:      f32,
    zcr_norm:    f32,
    voicing_r1:  f32,
    snr_linear:  f32,
    raw_active:  bool,
    is_speech:   bool,
    state:       Vad_State,
}

Vad_Detector :: struct {
    preemph_prev:    f32,
    noise_floor:     f32,
    energy_hist:     [HIST_LEN]f32,
    hist_idx:        u32,
    hist_count:      u32,
    state:           Vad_State,
    onset_counter:   u32,
    hangover_timer:  u32,
    onset_required:  u32,
    hangover_frames: u32,
    speech_frames:   u32,
    hangover_used:   u32,
    clicks_rejected: u32,
}

@(private)
vad_init :: proc "contextless" (v: ^Vad_Detector, init_floor: f32, onset_req: u32, hangover_len: u32) {
    v.preemph_prev    = 0.0
    v.noise_floor     = init_floor
    for i in 0 ..< HIST_LEN {
        v.energy_hist[i] = init_floor
    }
    v.hist_idx        = 0
    v.hist_count      = 0
    v.state           = .SILENCE
    v.onset_counter   = 0
    v.hangover_timer  = 0
    v.onset_required  = onset_req
    v.hangover_frames = hangover_len
    v.speech_frames   = 0
    v.hangover_used   = 0
    v.clicks_rejected = 0
}

@(private)
vad_process_frame :: proc "contextless" (v: ^Vad_Detector, samples: []f32) -> Frame_Features {
    n := len(samples)
    sum_sq: f32 = 0.0
    sum_cross: f32 = 0.0
    zcr_count: u32 = 0

    prev_y: f32 = 0.0
    prev_sign: i32 = 0

    for i in 0 ..< n {
        x := samples[i]
        // 1st-order pre-emphasis filter: y[n] = x[n] - 0.65 * x[n-1]
        y := x - 0.65 * v.preemph_prev
        v.preemph_prev = x

        sum_sq += y * y
        if i > 0 {
            sum_cross += y * prev_y
        }
        prev_y = y

        // Deadband ZCR counter ignores sub-LSB floor jitter
        cur_sign: i32 = prev_sign
        if y > 0.0025 {
            cur_sign = 1
        } else if y < -0.0025 {
            cur_sign = -1
        }
        if i > 0 && cur_sign != 0 && prev_sign != 0 && cur_sign != prev_sign {
            zcr_count += 1
        }
        if cur_sign != 0 {
            prev_sign = cur_sign
        }
    }

    mean_sq := sum_sq / f32(n)
    zcr_norm := f32(zcr_count) / f32(n - 1)
    voicing_r1 := sum_cross / (sum_sq + 1.0e-9)

    // Update short-frame energy history ring buffer and track window minimum
    v.energy_hist[v.hist_idx] = mean_sq
    v.hist_idx = (v.hist_idx + 1) % HIST_LEN
    if v.hist_count < HIST_LEN {
        v.hist_count += 1
    }

    min_hist_e := mean_sq
    for k in 0 ..< int(v.hist_count) {
        if v.energy_hist[k] < min_hist_e {
            min_hist_e = v.energy_hist[k]
        }
    }

    snr := mean_sq / (v.noise_floor + 1.0e-7)

    // Multi-feature speech activity decision:
    // - Voiced speech: clear SNR >= 3.2x with structured autocorrelation or mid ZCR
    // - Unvoiced fricatives (/s/, /f/, /sh/): moderate SNR >= 2.2x with elevated ZCR
    // - High-energy speech burst: SNR >= 6.0x regardless of ZCR
    voiced_hit    := (snr >= 3.5) && (voicing_r1 > 0.12 || zcr_norm <= 0.42)
    fricative_hit := (snr >= 3.5) && (zcr_norm >= 0.32)
    loud_hit      := (snr >= 6.5)
    raw_active    := voiced_hit || fricative_hit || loud_hit

    // Adaptive noise floor tracking using minimum-statistics & silence updates
    if mean_sq < v.noise_floor {
        v.noise_floor += 0.25 * (mean_sq - v.noise_floor)
    } else if !raw_active && v.state == .SILENCE {
        v.noise_floor += 0.04 * (mean_sq - v.noise_floor)
    } else if v.hist_count == HIST_LEN && min_hist_e > v.noise_floor {
        v.noise_floor += 0.02 * (min_hist_e - v.noise_floor)
    }
    if v.noise_floor < 1.0e-5 {
        v.noise_floor = 1.0e-5
    }

    // Hangover-smoothed 4-state VAD state machine
    switch v.state {
    case .SILENCE:
        if raw_active {
            v.onset_counter = 1
            if v.onset_required <= 1 {
                v.state = .SPEECH
                v.hangover_timer = v.hangover_frames
            } else {
                v.state = .ONSET_CANDIDATE
            }
        }
    case .ONSET_CANDIDATE:
        if raw_active {
            v.onset_counter += 1
            if v.onset_counter >= v.onset_required {
                v.state = .SPEECH
                v.hangover_timer = v.hangover_frames
            }
        } else {
            v.onset_counter = 0
            v.clicks_rejected += 1
            v.state = .SILENCE
        }
    case .SPEECH:
        if raw_active {
            v.hangover_timer = v.hangover_frames
        } else {
            if v.hangover_timer > 0 {
                v.hangover_timer -= 1
                v.hangover_used += 1
                v.state = .HANGOVER
            } else {
                v.state = .SILENCE
            }
        }
    case .HANGOVER:
        if raw_active {
            v.state = .SPEECH
            v.hangover_timer = v.hangover_frames
        } else if v.hangover_timer > 0 {
            v.hangover_timer -= 1
            v.hangover_used += 1
        } else {
            v.state = .SILENCE
        }
    }

    is_speech := (v.state == .SPEECH || v.state == .HANGOVER)
    if is_speech {
        v.speech_frames += 1
    }

    return Frame_Features{
        energy     = mean_sq,
        zcr_norm   = zcr_norm,
        voicing_r1 = voicing_r1,
        snr_linear = snr,
        raw_active = raw_active,
        is_speech  = is_speech,
        state      = v.state,
    }
}
