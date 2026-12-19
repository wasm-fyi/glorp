#include "minkowski.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t MAX_SEGS = 512;
    ConvSeg *segs = (ConvSeg *)glorp_malloc(MAX_SEGS * sizeof(ConvSeg));

    uint64_t acc = glorp_fnv1a64_init();
    uint32_t run_idx = 0;

    for (uint32_t part = 0; part < 4; ++part) {
        Polygon2D P = build_cad_part(part);
        for (uint32_t tool = 0; tool < 3; ++tool) {
            double rad = (tool == 0) ? 7.5 : (tool == 1 ? 11.0 : 9.0);
            Polygon2D Q = build_tool_footprint(tool, rad);

            uint32_t exn_guards = 0;
            size_t n_segs = extract_convolution_cycles(&P, &Q, segs, MAX_SEGS, &exn_guards);
            MinkowskiStats st = solve_minkowski_arrangement(segs, n_segs, exn_guards, run_idx++);

            acc = glorp_fnv1a64_u64(acc, st.raw_conv_segs);
            acc = glorp_fnv1a64_u64(acc, st.split_segs);
            acc = glorp_fnv1a64_u64(acc, st.faces_total);
            acc = glorp_fnv1a64_u64(acc, st.faces_kept);
            acc = glorp_fnv1a64_u64(acc, st.exn_guards);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)(int64_t)(st.total_area * 100.0 + 0.5));
            acc = glorp_fnv1a64_u64(acc, (uint64_t)(int64_t)(st.total_perim * 100.0 + 0.5));
            acc = glorp_fnv1a64_u64(acc, st.geom_hash);
        }
    }

    return XXH64(&acc, sizeof(acc), 0x20260007ULL);
}
