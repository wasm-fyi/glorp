#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "bm_graph.hpp"
#include "bm_embed.hpp"
#include "bm_kuratowski.hpp"
#include "bm_verify.hpp"
#include "corpus.hpp"

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *hash = XXH64_createState();
    XXH64_reset(hash, 0xB07E82026B1C049ULL);

    int32_t planarCount = 0;
    int32_t k5Count = 0;
    int32_t k33Count = 0;
    uint64_t totalFaces = 0;
    uint64_t totalWitnessEdges = 0;

    for (int32_t idx = 0; idx < bm::NUM_CORPUS_CASES; idx++) {
        bm::GraphCase gc;
        bm::buildCorpusCase(idx, gc);

        bm::BoyerMyrvoldState state;
        state.init(&gc.graph);

        bm::PlanarEmbedding emb;
        bool isPlanar = bm::runBoyerMyrvold(state, &emb);

        if (isPlanar != gc.expectedPlanar) {
            return 0xDEAD1000ULL | (static_cast<uint64_t>(idx) << 8) | (isPlanar ? 1ULL : 0ULL);
        }

        if (isPlanar) {
            int32_t faces = 0;
            if (!bm::verifyPlanarEmbedding(gc.graph, emb, faces)) {
                return 0xDEAD2000ULL | static_cast<uint64_t>(idx);
            }
            planarCount++;
            totalFaces += static_cast<uint64_t>(faces);

            uint64_t rec[4] = {
                static_cast<uint64_t>(idx),
                static_cast<uint64_t>(emb.n),
                static_cast<uint64_t>(emb.m),
                static_cast<uint64_t>(faces)
            };
            XXH64_update(hash, rec, sizeof(rec));
            XXH64_update(hash, emb.adj, static_cast<size_t>(emb.m * 2) * sizeof(int32_t));
            emb.destroy();
        } else {
            bm::KuratowskiWitness kw;
            if (!bm::extractKuratowski(gc.graph, state, kw)) {
                return 0xDEAD3000ULL | static_cast<uint64_t>(idx);
            }
            if (!bm::verifyKuratowskiWitness(gc.graph, kw)) {
                return 0xDEAD4000ULL | static_cast<uint64_t>(idx);
            }

            if (kw.type == bm::KuratowskiType::K5) k5Count++;
            else if (kw.type == bm::KuratowskiType::K33) k33Count++;
            totalWitnessEdges += static_cast<uint64_t>(kw.numEdges);

            uint64_t rec[4] = {
                static_cast<uint64_t>(idx),
                static_cast<uint64_t>(kw.type),
                static_cast<uint64_t>(kw.numEdges),
                static_cast<uint64_t>(gc.graph.n)
            };
            XXH64_update(hash, rec, sizeof(rec));
            XXH64_update(hash, kw.edges, static_cast<size_t>(kw.numEdges) * sizeof(bm::Edge));
            kw.destroy();
        }

        state.destroy();
        gc.graph.destroy();
    }

    // Verify we exercised planar embeddings AND both K_5 and K_{3,3} Kuratowski witnesses!
    if (planarCount != 8 || k5Count < 2 || k33Count < 5) {
        return 0xDEAD5000ULL | (static_cast<uint64_t>(planarCount) << 16)
             | (static_cast<uint64_t>(k5Count) << 8) | static_cast<uint64_t>(k33Count);
    }

    uint64_t summary[5] = {
        static_cast<uint64_t>(planarCount),
        static_cast<uint64_t>(k5Count),
        static_cast<uint64_t>(k33Count),
        totalFaces,
        totalWitnessEdges
    };
    XXH64_update(hash, summary, sizeof(summary));

    uint64_t digest = XXH64_digest(hash);
    XXH64_freeState(hash);
    return digest;
}
