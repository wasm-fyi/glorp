#include "gdsii.hpp"
#include "xxhash.h"
#include <string.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *stream = (uint8_t *)glorp_malloc(16384);
    size_t stream_len = build_synthetic_gdsii_stream(stream, 16384);

    GdsLibrary lib;
    if (!parse_gdsii_stream(stream, stream_len, &lib)) {
        return 0xBAD00001ULL;
    }

    int32_t top_idx = -1;
    for (int32_t i = 0; i < lib.n_cells; i++) {
        if (strcmp(lib.cells[i].name, "TOP_CHIP") == 0) {
            top_idx = i;
            break;
        }
    }

    FlatList flat;
    flatten_gdsii_library(&lib, top_idx, &flat);

    TilePlane planes[LAYER_COUNT];
    for (int l = 0; l < LAYER_COUNT; l++) {
        plane_init(&planes[l], -400, -400, 2200, 1400);
    }
    for (int32_t i = 0; i < flat.count; i++) {
        const FlatRect &fr = flat.items[i];
        if (fr.layer < LAYER_COUNT) {
            plane_insert_rect(&planes[fr.layer], fr.r, 1);
        }
    }

    // Manhattan Boolean derivations:
    // 1. Transistor Gates = POLY AND DIFF
    // 2. Active non-gate = DIFF DIFF POLY
    // 3. M1 OR M2 conductor union
    TilePlane gates, active_sd, metal_union;
    plane_boolean_op(&planes[LAYER_POLY], &planes[LAYER_DIFF], 1, &gates);
    plane_boolean_op(&planes[LAYER_DIFF], &planes[LAYER_POLY], 2, &active_sd);
    plane_boolean_op(&planes[LAYER_M1],   &planes[LAYER_M2],   0, &metal_union);

    DrcReport drc;
    run_drc_checks(planes, &drc);

    uint64_t h = XXH64(stream, stream_len, 14695981039346656037ULL);
    h = glorp_fnv1a64_u64(h, (uint64_t)flat.count);
    for (int l = 0; l < LAYER_COUNT; l++) {
        h = plane_hash(&planes[l], h);
    }
    h = plane_hash(&gates, h);
    h = plane_hash(&active_sd, h);
    h = plane_hash(&metal_union, h);

    h = glorp_fnv1a64_u64(h, (uint64_t)drc.count);
    h = glorp_fnv1a64_u64(h, drc.total_solid_area);
    h = glorp_fnv1a64_u64(h, drc.total_perimeter);
    if (drc.count > 0) {
        h = XXH64(drc.items, (size_t)drc.count * sizeof(DrcViolation), h);
    }
    return h;
}
