#include "sid6581.hpp"

namespace sid {

static constexpr uint16_t RATE_PERIODS[16] = {
    9, 32, 63, 95, 149, 220, 267, 313,
    392, 977, 1954, 3126, 3907, 11720, 19532, 31251,
};

static uint8_t exp_period_for_level(uint8_t lvl) {
    if (lvl == 0xff) return 1;
    if (lvl >= 0x5d) return 1;
    if (lvl >= 0x36) return 2;
    if (lvl >= 0x1a) return 4;
    if (lvl >= 0x0e) return 8;
    if (lvl >= 0x06) return 16;
    if (lvl == 0x00) return 1;
    return 30;
}

void Sid6581::reset() {
    for (int i = 0; i < 29; ++i) regs[i] = 0;
    for (int i = 0; i < 3; ++i) {
        SidVoice &v = voices[i];
        v.freq = 0;
        v.pw = 0;
        v.ctrl = 0;
        v.ad = 0;
        v.sr = 0;
        v.acc = 0;
        v.prev_acc = 0;
        v.lfsr = 0x7ffff8u;
        v.env_state = SidVoice::RELEASE;
        v.env_level = 0;
        v.rate_cnt = 0;
        v.exp_cnt = 0;
        v.exp_period = 1;
        v.prev_gate = false;
        v.hold_zero = true;
    }
    filter.fc = 0;
    filter.res_filt = 0;
    filter.mode_vol = 0;
    filter.vlp = 0;
    filter.vbp = 0;
    filter.vhp = 0;
}

void Sid6581::write_reg(uint8_t reg, uint8_t val) {
    if (reg >= 29) return;
    regs[reg] = val;

    if (reg < 21) {
        uint8_t v_idx = reg / 7;
        uint8_t r = reg % 7;
        SidVoice &v = voices[v_idx];
        switch (r) {
            case 0: v.freq = (v.freq & 0xff00u) | val; break;
            case 1: v.freq = (v.freq & 0x00ffu) | (static_cast<uint16_t>(val) << 8); break;
            case 2: v.pw = (v.pw & 0x0f00u) | val; break;
            case 3: v.pw = (v.pw & 0x00ffu) | (static_cast<uint16_t>(val & 0x0fu) << 8); break;
            case 4: {
                bool gate = (val & 0x01u) != 0;
                if (gate && !v.prev_gate) {
                    v.env_state = SidVoice::ATTACK;
                    v.hold_zero = false;
                } else if (!gate && v.prev_gate) {
                    v.env_state = SidVoice::RELEASE;
                }
                v.prev_gate = gate;
                if ((val & 0x08u) != 0) {
                    v.acc = 0;
                    v.lfsr = 0x7ffff8u;
                }
                v.ctrl = val;
                break;
            }
            case 5: v.ad = val; break;
            case 6: v.sr = val; break;
        }
    } else {
        switch (reg) {
            case 21: filter.fc = (filter.fc & 0x07f8u) | (val & 0x07u); break;
            case 22: filter.fc = (filter.fc & 0x0007u) | (static_cast<uint16_t>(val) << 3); break;
            case 23: filter.res_filt = val; break;
            case 24: filter.mode_vol = val; break;
            default: break;
        }
    }
}

void Sid6581::clock_envelope(SidVoice &v) {
    uint8_t rate_idx;
    if (v.env_state == SidVoice::ATTACK) {
        rate_idx = (v.ad >> 4) & 0x0fu;
    } else if (v.env_state == SidVoice::DECAY_SUSTAIN) {
        rate_idx = v.ad & 0x0fu;
    } else {
        rate_idx = v.sr & 0x0fu;
    }

    uint16_t period = RATE_PERIODS[rate_idx];
    if (++v.rate_cnt < period) return;
    v.rate_cnt = 0;

    if (v.env_state == SidVoice::ATTACK) {
        if (!v.hold_zero) {
            if (++v.env_level == 0xffu) {
                v.env_state = SidVoice::DECAY_SUSTAIN;
                v.exp_period = exp_period_for_level(v.env_level);
            }
        }
        return;
    }

    if (++v.exp_cnt < v.exp_period) return;
    v.exp_cnt = 0;

    if (v.hold_zero) return;

    uint8_t sustain = static_cast<uint8_t>((v.sr & 0xf0u) | ((v.sr >> 4) & 0x0fu));
    if (v.env_state == SidVoice::DECAY_SUSTAIN) {
        if (v.env_level > sustain) {
            v.env_level--;
        }
    } else {
        if (v.env_level > 0) {
            v.env_level--;
        } else {
            v.hold_zero = true;
        }
    }
    v.exp_period = exp_period_for_level(v.env_level);
}

void Sid6581::clock_cycles(uint32_t cycles) {
    for (uint32_t c = 0; c < cycles; ++c) {
        for (int i = 0; i < 3; ++i) {
            SidVoice &v = voices[i];
            v.prev_acc = v.acc;
            if ((v.ctrl & 0x08u) == 0) {
                v.acc = (v.acc + v.freq) & 0xffffffu;
            }

            // Clock 23-bit noise LFSR on accumulator bit 19 rising edge
            if (((~v.prev_acc) & v.acc) & 0x080000u) {
                uint32_t fb = ((v.lfsr >> 22) ^ (v.lfsr >> 17)) & 1u;
                v.lfsr = ((v.lfsr << 1) | fb) & 0x7fffffu;
                if (v.lfsr == 0) v.lfsr = 0x7ffff8u;
            }
            clock_envelope(v);
        }

        // Apply hard sync across voice ring: voice[i] synced by voice[(i + 2) % 3]
        for (int i = 0; i < 3; ++i) {
            SidVoice &v = voices[i];
            if ((v.ctrl & 0x02u) != 0) {
                const SidVoice &mod = voices[(i + 2) % 3];
                if (((~mod.prev_acc) & mod.acc) & 0x800000u) {
                    v.acc = 0;
                }
            }
        }
    }
}

uint16_t Sid6581::voice_waveform(uint32_t idx) const {
    const SidVoice &v = voices[idx];
    const SidVoice &mod = voices[(idx + 2) % 3];
    uint8_t wf = (v.ctrl >> 4) & 0x0fu;
    if (wf == 0) return 0x800u;

    uint16_t out = 0xfffu;
    if (wf & 0x01u) {
        // Triangle (with optional ring modulation)
        uint32_t msb = v.acc & 0x800000u;
        if (v.ctrl & 0x04u) {
            msb ^= (mod.acc & 0x800000u);
        }
        uint16_t tri = static_cast<uint16_t>((msb ? ~v.acc : v.acc) >> 11) & 0xfffu;
        out &= tri;
    }
    if (wf & 0x02u) {
        // Sawtooth
        uint16_t saw = static_cast<uint16_t>(v.acc >> 12) & 0xfffu;
        out &= saw;
    }
    if (wf & 0x04u) {
        // Pulse
        uint16_t pul = ((v.acc >> 12) >= v.pw) ? 0xfffu : 0x000u;
        out &= pul;
    }
    if (wf & 0x08u) {
        // 12-bit noise from LFSR taps
        uint32_t l = v.lfsr;
        uint16_t n = static_cast<uint16_t>(
            ((l & (1u << 22)) >> 11) |
            ((l & (1u << 20)) >> 10) |
            ((l & (1u << 16)) >> 7) |
            ((l & (1u << 13)) >> 5) |
            ((l & (1u << 11)) >> 4) |
            ((l & (1u << 7)) >> 1) |
            ((l & (1u << 4)) << 1) |
            ((l & (1u << 2)) << 2)
        ) & 0xfffu;
        out &= n;
    }
    return out;
}

int16_t Sid6581::sample() {
    int32_t vi = 0;
    int32_t vnf = 0;

    for (uint32_t i = 0; i < 3; ++i) {
        if (i == 2 && (filter.mode_vol & 0x80u) != 0) {
            continue; // Voice 3 muted by 3OFF
        }
        int32_t wf = static_cast<int32_t>(voice_waveform(i)) - 0x800;
        int32_t vout = (wf * static_cast<int32_t>(voices[i].env_level)) >> 8;
        if ((filter.res_filt & (1u << i)) != 0) {
            vi += vout;
        } else {
            vnf += vout;
        }
    }

    // 12-bit fixed-point State-Variable Filter (SVF)
    // Cutoff coeff f in [16..1024], damping q = 1024 / (1 + res/3)
    int32_t f = 24 + ((static_cast<int32_t>(filter.fc) * 980) >> 11);
    int32_t res = (filter.res_filt >> 4) & 0x0fu;
    int32_t q_damp = 1024 - (res * 54); // higher resonance -> lower damping

    filter.vhp = vi - ((filter.vbp * q_damp) >> 10) - filter.vlp;
    filter.vbp += (f * filter.vhp) >> 10;
    filter.vlp += (f * filter.vbp) >> 10;

    // Soft clamp SVF states to 16-bit safe range
    if (filter.vbp > 32767) filter.vbp = 32767;
    if (filter.vbp < -32768) filter.vbp = -32768;
    if (filter.vlp > 32767) filter.vlp = 32767;
    if (filter.vlp < -32768) filter.vlp = -32768;

    int32_t vf = 0;
    if (filter.mode_vol & 0x10u) vf += filter.vlp;
    if (filter.mode_vol & 0x20u) vf += filter.vbp;
    if (filter.mode_vol & 0x40u) vf += filter.vhp;

    int32_t vol = filter.mode_vol & 0x0fu;
    int32_t mixed = ((vnf + vf) * vol) >> 3;
    if (mixed > 32767) mixed = 32767;
    if (mixed < -32768) mixed = -32768;
    return static_cast<int16_t>(mixed);
}

} // namespace sid
