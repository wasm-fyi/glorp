#ifndef DSP_NODES_H
#define DSP_NODES_H

#include <stdint.h>
#include <stdbool.h>
#include <stdalign.h>

#define DSP_BLOCK_SIZE 128
#define DSP_SAMPLE_RATE 48000.0f
#define DSP_DELAY_CAP 4096

typedef enum {
    DSP_NODE_OSC_SAW = 0,
    DSP_NODE_OSC_SIN = 1,
    DSP_NODE_ADSR    = 2,
    DSP_NODE_BIQUAD  = 3,
    DSP_NODE_DELAY   = 4,
    DSP_NODE_VCA_MUL = 5,
    DSP_NODE_SOFTCLIP = 6,
    DSP_NODE_MIX_SUM = 7
} DspNodeKind;

typedef enum {
    ADSR_IDLE = 0,
    ADSR_ATTACK,
    ADSR_DECAY,
    ADSR_SUSTAIN,
    ADSR_RELEASE
} AdsrStage;

typedef struct {
    alignas(16) float samples[DSP_BLOCK_SIZE];
} AudioBus;

typedef struct {
    uint8_t kind;
    uint8_t active;
    int8_t  in_bus_a;
    int8_t  in_bus_b;   // secondary input or CV modulation bus (-1 if unused)
    int8_t  out_bus;

    // Oscillator state
    float phase;
    float freq_hz;
    float amp;

    // ADSR state
    uint8_t adsr_stage;
    uint8_t gate;
    float env_val;
    float attack_inc;
    float decay_mul;
    float sustain_lvl;
    float release_mul;

    // Biquad DF2T state
    float b0, b1, b2, a1, a2;
    float z1, z2;
    float cutoff_hz;
    float q_res;

    // Delay line state
    float* delay_buf;
    uint32_t delay_write;
    uint32_t delay_samples;
    float feedback;
    float wet_mix;
} DspNode;

void dsp_bus_clear(AudioBus* bus);
void dsp_bus_copy(AudioBus* dst, const AudioBus* src);
void dsp_bus_mix_add_simd(AudioBus* dst, const AudioBus* src, float gain);

void dsp_biquad_update_lpf(DspNode* n, float cutoff_hz, float q);
void dsp_eval_node(DspNode* n, AudioBus* buses);

#endif
