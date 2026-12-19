#include "acoustic.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    AcousticMap *map = (AcousticMap *)glorp_malloc(sizeof(AcousticMap));
    map->init_stealth_level();

    const GuardListener guards[6] = {
        { 1,  { 15.5f, 6.0f },  { -1.0f, 0.0f }, 36.0f },
        { 5,  { 17.0f, 15.5f }, { 0.0f, -1.0f }, 38.0f },
        { 6,  { 28.5f, 16.5f }, { 1.0f, 0.0f },  35.0f },
        { 7,  { 40.5f, 15.5f }, { -1.0f, 0.0f }, 37.0f },
        { 10, { 28.0f, 27.5f }, { 0.0f, -1.0f }, 38.0f },
        { 11, { 40.5f, 28.5f }, { 0.0f, 1.0f },  40.0f },
    };

    const SoundSource events[5] = {
        /* Footsteps in Entry Courtyard */
        { 0,  { 6.0f, 5.5f },   { 52.0f, 48.0f, 42.0f, 35.0f } },
        /* Sprint in Storage near air vent */
        { 4,  { 8.5f, 17.5f },  { 68.0f, 66.0f, 60.0f, 52.0f } },
        /* Distraction coin toss in Cafeteria */
        { 9,  { 19.0f, 28.0f }, { 56.0f, 68.0f, 74.0f, 70.0f } },
        /* Suppressed gunshot in West Hall */
        { 2,  { 27.0f, 5.5f },  { 82.0f, 78.0f, 68.0f, 56.0f } },
        /* Glass shatter near Security Hub */
        { 5,  { 15.5f, 12.0f }, { 78.0f, 88.0f, 92.0f, 86.0f } },
    };

    int32_t *out_words = (int32_t *)glorp_malloc(3 * 5 * 6 * 6 * sizeof(int32_t));
    size_t cursor = 0;

    for (int state = 0; state < 3; state++) {
        if (state == 1) {
            /* Guard opens Armory & Server doors during patrol */
            map->set_portal_openness(2, 0.90f);
            map->set_portal_openness(11, 0.85f);
            map->set_portal_openness(12, 0.70f);
        } else if (state == 2) {
            /* Lockdown: steel bulkheads sealed, ajar doors shut */
            map->set_portal_openness(2, 0.0f);
            map->set_portal_openness(6, 0.0f);
            map->set_portal_openness(13, 0.0f);
            map->set_portal_openness(16, 0.0f);
        }

        for (int e = 0; e < 5; e++) {
            for (int g = 0; g < 6; g++) {
                AcousticReading r = map->trace_guard_sound(events[e], guards[g]);
                out_words[cursor++] = (int32_t)(r.eff_distance_m * 1000.0f);
                out_words[cursor++] = (int32_t)(r.perceived_db * 1000.0f);
                out_words[cursor++] = (int32_t)(r.arrival_dir_x * 10000.0f);
                out_words[cursor++] = (int32_t)(r.arrival_dir_y * 10000.0f);
                out_words[cursor++] = r.hops;
                out_words[cursor++] = (int32_t)r.alert_level;
            }
        }
    }

    uint64_t digest = XXH64(out_words, cursor * sizeof(int32_t), 0x41434F5553544943ULL);
    glorp_free(out_words);
    glorp_free(map);
    return digest;
}
