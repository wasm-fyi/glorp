#include "music.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

/* C Dorian / minor-modal harmonic palette:
 * 0: i  (C-Eb-G)   1: ii° (D-F-Ab)  2: III (Eb-G-Bb) 3: iv (F-Ab-C)
 * 4: v  (G-Bb-D)   5: V   (G-B-D)   6: VI  (Ab-C-Eb) 7: VII (Bb-D-F)
 */
static const int8_t CHORD_PC[NUM_CHORDS][3] = {
    {0, 3, 7},  {2, 5, 8},  {3, 7, 10}, {5, 8, 0},
    {7, 10, 2}, {7, 11, 2}, {8, 0, 3},  {10, 2, 5}
};

/* Markov transition weights [mood][from_chord][to_chord] (scaled integers) */
static const uint16_t MARKOV_TRANS[4][NUM_CHORDS][NUM_CHORDS] = {
    /* EXPLORE: smooth diatonic & plagal motion */
    {
        {8, 12, 22, 26, 12, 6, 10, 14},
        {10, 4, 14, 16, 20, 22, 8, 6},
        {18, 10, 4, 24, 12, 8, 16, 8},
        {24, 12, 10, 6, 18, 16, 8, 6},
        {28, 6, 14, 12, 4, 12, 16, 8},
        {42, 4, 8, 6, 4, 4, 24, 8},
        {16, 12, 18, 20, 10, 10, 4, 10},
        {26, 6, 20, 12, 14, 8, 10, 4},
    },
    /* STEALTH: chromatic mediant & suspended minor ambiguity */
    {
        {14, 16, 18, 18, 10, 4, 14, 6},
        {12, 8, 16, 22, 14, 12, 10, 6},
        {20, 14, 8, 14, 12, 6, 18, 8},
        {18, 16, 14, 8, 14, 10, 14, 6},
        {22, 10, 14, 16, 8, 10, 12, 8},
        {34, 8, 10, 8, 6, 6, 22, 6},
        {22, 12, 18, 16, 8, 8, 8, 8},
        {20, 10, 18, 14, 14, 6, 12, 6},
    },
    /* COMBAT: driving V -> i and VII -> i cadences */
    {
        {6, 10, 14, 22, 14, 14, 10, 10},
        {8, 4, 8, 14, 18, 36, 6, 6},
        {14, 8, 4, 22, 14, 14, 14, 10},
        {18, 12, 8, 4, 16, 28, 8, 6},
        {30, 6, 10, 12, 4, 18, 12, 8},
        {48, 2, 4, 6, 4, 4, 24, 8},
        {12, 14, 12, 20, 10, 22, 4, 6},
        {34, 4, 14, 10, 14, 12, 8, 4},
    },
    /* BOSS: intense V / ii° / VI deceptive surges */
    {
        {4, 18, 10, 20, 8, 22, 12, 6},
        {6, 4, 6, 12, 12, 44, 10, 6},
        {12, 14, 4, 18, 10, 20, 16, 6},
        {14, 16, 8, 4, 12, 34, 8, 4},
        {28, 8, 8, 10, 4, 24, 12, 6},
        {46, 4, 4, 4, 4, 4, 28, 6},
        {10, 18, 10, 18, 8, 28, 4, 4},
        {32, 8, 12, 8, 10, 20, 6, 4},
    }
};

static int32_t satb_voice_cost(const Voicing4 *prev, const int32_t cand[4]) {
    /* Enforce strict SATB voice ordering and range: B[40..60], T[48..67], A[55..74], S[60..81] */
    if (cand[0] >= cand[1] || cand[1] >= cand[2] || cand[2] >= cand[3]) return 100000;
    if (cand[1] - cand[0] > 16 || cand[2] - cand[1] > 12 || cand[3] - cand[2] > 12) return 50000;

    v128_t vp = wasm_v128_load((const void *)prev->voices);
    v128_t vc = wasm_v128_load((const void *)cand);
    v128_t diff = wasm_i32x4_abs(wasm_i32x4_sub(vc, vp));
    v128_t big_jump = wasm_i32x4_gt(diff, wasm_i32x4_splat(7));
    v128_t jump_pen = wasm_i32x4_relaxed_laneselect(wasm_i32x4_splat(14), wasm_i32x4_splat(0), big_jump);
    v128_t tot = wasm_i32x4_add(diff, jump_pen);

    int32_t cost = wasm_i32x4_extract_lane(tot, 0) * 2
                 + wasm_i32x4_extract_lane(tot, 1) * 3
                 + wasm_i32x4_extract_lane(tot, 2) * 3
                 + wasm_i32x4_extract_lane(tot, 3) * 2;

    /* Penalize parallel fifths (7 semitones) and parallel octaves (12 semitones) */
    for (int i = 0; i < 4; i++) {
        for (int j = i + 1; j < 4; j++) {
            int32_t d_prev = (prev->voices[j] - prev->voices[i]) % 12;
            int32_t d_curr = (cand[j] - cand[i]) % 12;
            int32_t dir_i = cand[i] - prev->voices[i];
            int32_t dir_j = cand[j] - prev->voices[j];
            if (dir_i != 0 && ((dir_i > 0) == (dir_j > 0))) {
                if ((d_prev == 7 && d_curr == 7) || (d_prev == 0 && d_curr == 0)) {
                    cost += 28;
                }
            }
        }
    }
    return cost;
}

static Voicing4 solve_best_voicing(const Voicing4 *prev, uint8_t chord_id) {
    Voicing4 best = *prev;
    best.chord_id = chord_id;
    best.penalty = 1000000;

    int32_t bass_pc = CHORD_PC[chord_id][0];
    int32_t third_pc = CHORD_PC[chord_id][1];
    int32_t fifth_pc = CHORD_PC[chord_id][2];

    int32_t bass_cands[2] = { 36 + bass_pc, 48 + bass_pc };
    int32_t upper_pcs[3] = { bass_pc, third_pc, fifth_pc };

    for (int bi = 0; bi < 2; bi++) {
        int32_t b = bass_cands[bi];
        if (b < 38 || b > 58) continue;
        for (int ti = 0; ti < 3; ti++) {
            for (int toct = 48; toct <= 60; toct += 12) {
                int32_t t = toct + upper_pcs[ti];
                for (int ai = 0; ai < 3; ai++) {
                    for (int aoct = 60; aoct <= 72; aoct += 12) {
                        int32_t a = aoct + upper_pcs[ai];
                        for (int si = 0; si < 3; si++) {
                            for (int soct = 60; soct <= 72; soct += 12) {
                                int32_t s = soct + upper_pcs[si];
                                /* Ensure all 3 triad pitch classes are represented */
                                uint32_t pc_mask = (1u << (b % 12)) | (1u << (t % 12))
                                                 | (1u << (a % 12)) | (1u << (s % 12));
                                uint32_t req = (1u << bass_pc) | (1u << third_pc) | (1u << fifth_pc);
                                if ((pc_mask & req) != req) continue;

                                int32_t cand[4] = { b, t, a, s };
                                int32_t cost = satb_voice_cost(prev, cand);
                                if (cost < best.penalty) {
                                    best.penalty = cost;
                                    for (int v = 0; v < 4; v++) best.voices[v] = cand[v];
                                    best.inversion = 0;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    return best;
}

__attribute__((noinline))
static void walk_phrase_tail(GameMood mood, int32_t bar, int32_t num_bars, uint8_t cur_chord,
                             uint64_t *rng, Voicing4 *out_chords, int32_t *out_lead_notes) {
    if (bar >= num_bars) return;

    const uint16_t *row = MARKOV_TRANS[mood][cur_chord];
    uint32_t total = 0;
    for (int i = 0; i < NUM_CHORDS; i++) total += row[i];
    uint32_t pick = (uint32_t)(glorp_splitmix64(rng) % total);
    uint8_t next_chord = 0;
    uint32_t acc = 0;
    for (int i = 0; i < NUM_CHORDS; i++) {
        acc += row[i];
        if (pick < acc) {
            next_chord = (uint8_t)i;
            break;
        }
    }
    /* Force cadential resolution at phrase boundary */
    if (bar == num_bars - 2) next_chord = 5;
    if (bar == num_bars - 1) next_chord = 0;

    out_chords[bar] = solve_best_voicing(&out_chords[bar - 1], next_chord);

    /* Generate 4 melody notes per bar around the soprano voice */
    int32_t sop = out_chords[bar].voices[3];
    for (int beat = 0; beat < 4; beat++) {
        uint64_t r = glorp_splitmix64(rng);
        int32_t tone = CHORD_PC[next_chord][(int)(r % 3)];
        int32_t note = 72 + tone;
        while (note < sop + 2) note += 12;
        while (note > 86) note -= 12;
        out_lead_notes[bar * 4 + beat] = note;
    }

    __attribute__((musttail))
    return walk_phrase_tail(mood, bar + 1, num_bars, next_chord, rng, out_chords, out_lead_notes);
}

void generate_harmonic_phrase(GameMood mood, int32_t num_bars, uint64_t *rng,
                              Voicing4 *out_chords, int32_t *out_lead_notes) {
    out_chords[0].voices[0] = 48; /* C3 */
    out_chords[0].voices[1] = 55; /* G3 */
    out_chords[0].voices[2] = 63; /* Eb4 */
    out_chords[0].voices[3] = 72; /* C5 */
    out_chords[0].chord_id = 0;
    out_chords[0].inversion = 0;
    out_chords[0].penalty = 0;
    for (int beat = 0; beat < 4; beat++) {
        out_lead_notes[beat] = 72 + CHORD_PC[0][beat % 3];
    }
    walk_phrase_tail(mood, 1, num_bars, 0, rng, out_chords, out_lead_notes);
}
