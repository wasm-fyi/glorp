#pragma once

#include <stdint.h>

namespace sid {

struct SidVoice {
    uint16_t freq;
    uint16_t pw;
    uint8_t ctrl;
    uint8_t ad;
    uint8_t sr;

    uint32_t acc;
    uint32_t prev_acc;
    uint32_t lfsr;

    // ADSR state
    enum EnvState : uint8_t {
        ATTACK = 0,
        DECAY_SUSTAIN = 1,
        RELEASE = 2,
    };
    EnvState env_state;
    uint8_t env_level;
    uint16_t rate_cnt;
    uint8_t exp_cnt;
    uint8_t exp_period;
    bool prev_gate;
    bool hold_zero;
};

struct SidFilter {
    uint16_t fc;       // 11-bit cutoff
    uint8_t res_filt;  // [7:4] resonance, [3:0] voice routing
    uint8_t mode_vol;  // [7] 3OFF, [6:4] HP/BP/LP, [3:0] master vol

    int32_t vlp;
    int32_t vbp;
    int32_t vhp;
};

class Sid6581 {
public:
    SidVoice voices[3];
    SidFilter filter;
    uint8_t regs[29];

    void reset();
    void write_reg(uint8_t reg, uint8_t val);
    void clock_cycles(uint32_t cycles);
    int16_t sample();

private:
    void clock_envelope(SidVoice &v);
    uint16_t voice_waveform(uint32_t idx) const;
};

} // namespace sid
