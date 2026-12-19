#ifndef MODAL_SOUND_H
#define MODAL_SOUND_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define SAMPLE_RATE 48000.0f
#define NUM_MODES 64
#define NUM_CHANNELS 4
#define FRAME_LEN 4096
#define FFT_N 1024
#define MAX_EVENTS 24

enum {
    MAT_STEEL_BELL = 0,
    MAT_ALUMINUM_PLATE = 1,
    MAT_GLASS_ROD = 2
};

enum {
    EXCITE_HERTZ = 0,
    EXCITE_SCRAPE = 1,
    EXCITE_SHATTER = 2
};

typedef struct {
    int32_t kind;
    int32_t contact_node;
    int32_t start_sample;
    int32_t end_sample;
    float amplitude;
    float param;
} ContactEvent;

typedef struct __attribute__((aligned(16))) {
    float freq[NUM_MODES];
    float a1[NUM_MODES];
    float a2[NUM_MODES];
    float y1[NUM_MODES];
    float y2[NUM_MODES];
    float gains[NUM_CHANNELS][NUM_MODES];
    float active_gain[NUM_MODES];
} ModalBank;

extern void modal_v3_reset(void);
extern float modal_eval_exciter(int32_t kind, int32_t n, int32_t t0, float param);
extern float modal_guard_nyquist(float freq, float max_freq);
extern int32_t modal_clamped_count(void);

void init_modal_bank(ModalBank* bank, int32_t material_id);
void reset_modal_states(ModalBank* bank);
void synthesize_events(
    ModalBank* bank,
    const ContactEvent* events,
    int32_t num_events,
    float* out_pcm,
    int32_t num_samples
);

#endif
