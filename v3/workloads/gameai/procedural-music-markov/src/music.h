#ifndef MUSIC_H
#define MUSIC_H

#include <stdint.h>

#define NUM_CHORDS 8
#define NUM_VOICES 4
#define MAX_STEPS 32

typedef enum {
    MOOD_EXPLORE = 0,
    MOOD_STEALTH = 1,
    MOOD_COMBAT  = 2,
    MOOD_BOSS    = 3
} GameMood;

typedef struct {
    int32_t voices[NUM_VOICES]; /* MIDI note numbers: Bass, Tenor, Alto, Soprano */
    uint8_t chord_id;
    uint8_t inversion;
    int32_t penalty;
} Voicing4;

/* Bjorklund Euclidean rhythm generator returning step bitmask (LSB = step 0) */
uint32_t bjorklund_rhythm(int32_t pulses, int32_t steps);

/* Generate rotated 4-track Euclidean percussion pattern for a given intensity mood */
void generate_percussion_bar(GameMood mood, int32_t bar_idx, uint32_t out_masks[4]);

/* Adaptive Markov chord walk + constraint-checked SATB 4-voice solver */
void generate_harmonic_phrase(GameMood mood, int32_t num_bars, uint64_t *rng,
                              Voicing4 *out_chords, int32_t *out_lead_notes);

/* Synthesize control-rate + audio envelope samples using relaxed-SIMD 4-voice mix */
uint64_t synthesize_and_hash_phrase(const Voicing4 *chords, const int32_t *lead_notes,
                                    const uint32_t *perc_masks, int32_t num_bars);

#endif
