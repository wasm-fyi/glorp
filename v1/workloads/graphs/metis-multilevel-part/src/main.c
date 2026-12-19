#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "graph.h"
#include "kway.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    Graph *mesh = graph_build_fem_mesh_16k(0x4E7152026C0A5E11ULL);
    if (!mesh || mesh->nvtxs != 16384) {
        return 0xDEAD0001ULL;
    }

    int32_t *part8 = (int32_t *)glorp_malloc((size_t)mesh->nvtxs * sizeof(int32_t));
    int32_t *part16 = (int32_t *)glorp_malloc((size_t)mesh->nvtxs * sizeof(int32_t));
    if (!part8 || !part16) {
        return 0xDEAD0002ULL;
    }

    /* Run 1: 8-way multilevel recursive bisection + direct 8-way boundary polish */
    int32_t levels8 = 0;
    recursive_kway_partition(mesh, 8, part8, 0x1122334455667788ULL, &levels8);
    int64_t cut8_before = graph_compute_edge_cut(mesh, part8);
    int64_t cut8_refined = kway_boundary_refine(mesh, 8, part8, 1030, 8);
    PartStats st8 = graph_evaluate_partition(mesh, part8, 8);

    if (!st8.valid || st8.edge_cut != cut8_refined || st8.edge_cut > cut8_before || st8.imbalance_milli > 1060) {
        return 0xDEAD0010ULL | (uint64_t)(st8.imbalance_milli & 0xFFFF);
    }

    /* Run 2: 16-way multilevel recursive bisection + direct 16-way boundary polish */
    int32_t levels16 = 0;
    recursive_kway_partition(mesh, 16, part16, 0xCAFEBABE9E3779B9ULL, &levels16);
    int64_t cut16_before = graph_compute_edge_cut(mesh, part16);
    int64_t cut16_refined = kway_boundary_refine(mesh, 16, part16, 1040, 8);
    PartStats st16 = graph_evaluate_partition(mesh, part16, 16);

    if (!st16.valid || st16.edge_cut != cut16_refined || st16.edge_cut > cut16_before || st16.imbalance_milli > 1080) {
        return 0xDEAD0020ULL | (uint64_t)(st16.imbalance_milli & 0xFFFF);
    }

    /* Hash partition assignments and quality metrics using real vendored xxHash64 */
    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4E71516B2026ULL);

    uint64_t header[14] = {
        (uint64_t)mesh->nvtxs,
        (uint64_t)mesh->nedges,
        (uint64_t)mesh->tvwgt,
        (uint64_t)levels8,
        (uint64_t)cut8_before,
        (uint64_t)st8.edge_cut,
        (uint64_t)st8.comm_vol,
        (uint64_t)st8.imbalance_milli,
        (uint64_t)levels16,
        (uint64_t)cut16_before,
        (uint64_t)st16.edge_cut,
        (uint64_t)st16.comm_vol,
        (uint64_t)st16.imbalance_milli,
        (uint64_t)(st8.max_pwgt ^ st16.max_pwgt)
    };
    XXH64_update(st, header, sizeof(header));
    XXH64_update(st, part8, (size_t)mesh->nvtxs * sizeof(int32_t));
    XXH64_update(st, part16, (size_t)mesh->nvtxs * sizeof(int32_t));

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);

    glorp_free(part16);
    glorp_free(part8);
    graph_free(mesh);
    return digest;
}
