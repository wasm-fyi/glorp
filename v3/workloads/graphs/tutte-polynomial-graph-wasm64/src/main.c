#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "tutte.h"
#include "poly.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    TutteCase *cases = (TutteCase *)glorp_malloc(10 * sizeof(TutteCase));
    TuttePoly *poly = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
    uint32_t num_cases = build_tutte_suite(cases, 10);

    uint64_t running = 0x5455545445323032ULL;

    for (uint32_t i = 0; i < num_cases; i++) {
        TutteStats stats;
        tutte_solve(&cases[i].g, poly, &stats);

        int64_t t11 = poly_eval(poly, 1, 1); /* spanning trees */
        int64_t t21 = poly_eval(poly, 2, 1); /* spanning forests */
        int64_t t12 = poly_eval(poly, 1, 2); /* connected spanning subgraphs */
        int64_t t20 = poly_eval(poly, 2, 0); /* acyclic orientations */
        int64_t p3  = poly_eval(poly, -2, 0); /* chromatic eval at k=3 (up to sign * 3^c) */

        bool ok = true;
        if (cases[i].expected_spanning_trees >= 0) {
            ok = (t11 == cases[i].expected_spanning_trees);
        }

        uint64_t vals[9];
        vals[0] = (uint64_t)t11;
        vals[1] = (uint64_t)t21;
        vals[2] = (uint64_t)t12;
        vals[3] = (uint64_t)t20;
        vals[4] = (uint64_t)p3;
        vals[5] = ok ? 1ULL : 0ULL;
        vals[6] = stats.cache_hits ^ (stats.recursive_calls << 12);
        vals[7] = (stats.bridges_peeled << 20) ^ (stats.loops_peeled << 10) ^ stats.parallel_bundles;
        vals[8] = poly_hash(poly, running ^ (uint64_t)i);

        running = XXH64(vals, sizeof(vals), running ^ (uint64_t)(i + 1));
    }

    glorp_free(poly);
    glorp_free(cases);
    return running;
}
