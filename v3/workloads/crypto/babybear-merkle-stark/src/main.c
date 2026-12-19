#include "babybear.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

typedef struct {
    uint32_t d[DIGEST_ELEMS];
} digest_t;

static void build_merkle_tree(const fp4_t *evals, digest_t *nodes) {
    /* nodes[1 .. 2*NTT_SIZE - 1]: leaves at [NTT_SIZE .. 2*NTT_SIZE - 1] */
    for (uint32_t i = 0; i < NTT_SIZE; i++) {
        poseidon2_hash_leaf(&evals[i], i, nodes[NTT_SIZE + i].d);
    }
    for (uint32_t i = NTT_SIZE - 1u; i >= 1u; i--) {
        poseidon2_hash_two_to_one(nodes[2u * i].d, nodes[2u * i + 1u].d, nodes[i].d);
    }
}

static void open_merkle_path(const digest_t *nodes, uint32_t leaf_idx, digest_t path[NTT_LOG2]) {
    uint32_t cur = NTT_SIZE + leaf_idx;
    for (uint32_t lvl = 0; lvl < NTT_LOG2; lvl++) {
        uint32_t sib = cur ^ 1u;
        memcpy(&path[lvl], &nodes[sib], sizeof(digest_t));
        cur >>= 1;
    }
}

static void fold_merkle_path(const fp4_t *leaf_val, uint32_t leaf_idx,
                             const digest_t path[NTT_LOG2], digest_t *out_root) {
    digest_t cur;
    poseidon2_hash_leaf(leaf_val, leaf_idx, cur.d);
    uint32_t idx = leaf_idx;
    for (uint32_t lvl = 0; lvl < NTT_LOG2; lvl++) {
        digest_t next;
        if ((idx & 1u) == 0u) {
            poseidon2_hash_two_to_one(cur.d, path[lvl].d, next.d);
        } else {
            poseidon2_hash_two_to_one(path[lvl].d, cur.d, next.d);
        }
        cur = next;
        idx >>= 1;
    }
    *out_root = cur;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    stark_exn_reset();
    ntt_init();
    poseidon2_init();

    fp4_t *coeffs = (fp4_t *)glorp_malloc(NTT_SIZE * sizeof(fp4_t));
    fp4_t *evals  = (fp4_t *)glorp_malloc(NTT_SIZE * sizeof(fp4_t));
    fp4_t *rec    = (fp4_t *)glorp_malloc(NTT_SIZE * sizeof(fp4_t));
    digest_t *tree = (digest_t *)glorp_malloc((2u * NTT_SIZE) * sizeof(digest_t));
    if (!coeffs || !evals || !rec || !tree) __builtin_trap();

    uint64_t rng = 0x4241425942454152ULL;
    uint64_t acc = 0x517cc1b727220a95ULL;

    for (uint32_t round = 0; round < 3; round++) {
        for (uint32_t i = 0; i < NTT_SIZE; i++) {
            for (uint32_t k = 0; k < 4; k++) {
                coeffs[i].c[k] = (uint32_t)(glorp_splitmix64(&rng) % BABYBEAR_P);
            }
        }

        /* Bulk-memory copy + Forward 1024-pt F_p^4 NTT */
        memcpy(evals, coeffs, NTT_SIZE * sizeof(fp4_t));
        ntt_forward_fp4(evals);

        /* Inverse 1024-pt F_p^4 NTT + roundtrip identity check */
        memcpy(rec, evals, NTT_SIZE * sizeof(fp4_t));
        ntt_inverse_fp4(rec);
        for (uint32_t i = 0; i < NTT_SIZE; i++) {
            for (uint32_t k = 0; k < 4; k++) {
                if (rec[i].c[k] != coeffs[i].c[k]) __builtin_trap();
            }
        }

        /* Build Poseidon2 Merkle tree over 1024 F_p^4 NTT evaluations */
        build_merkle_tree(evals, tree);

        /* Query and verify 8 deterministic STARK opening paths using Wasm exceptions */
        const uint32_t queries[8] = {0u, 17u, 129u, 255u, 512u, 683u, 888u, 1023u};
        for (uint32_t q = 0; q < 8; q++) {
            uint32_t qidx = (queries[q] + round * 37u) & (NTT_SIZE - 1u);
            digest_t path[NTT_LOG2];
            digest_t computed_root;
            open_merkle_path(tree, qidx, path);
            fold_merkle_path(&evals[qidx], qidx, path, &computed_root);
            if (stark_verify_root_exn(computed_root.d, tree[1].d, (int32_t)qidx, (int32_t)NTT_LOG2) != 1) {
                __builtin_trap();
            }

            /* Exercise Wasm 3.0 exception catch_ref + throw_ref on tampered sibling path */
            path[q % NTT_LOG2].d[0] = bb_add(path[q % NTT_LOG2].d[0], 1u);
            fold_merkle_path(&evals[qidx], qidx, path, &computed_root);
            if (stark_verify_root_exn(computed_root.d, tree[1].d, (int32_t)qidx, (int32_t)(q % NTT_LOG2)) != -1) {
                __builtin_trap();
            }
        }

        acc = XXH64(tree[1].d, sizeof(digest_t), acc ^ round);
        acc = XXH64(evals, 64 * sizeof(fp4_t), acc);
    }

    uint64_t exn_d = (uint32_t)stark_exn_fault_digest();
    return acc ^ (exn_d * 0x9e3779b97f4a7c15ULL);
}
