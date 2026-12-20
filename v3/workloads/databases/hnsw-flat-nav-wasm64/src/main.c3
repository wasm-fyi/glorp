module main;

import heap;
import hnsw;

hnsw::HnswIndex g_index;
float[16 * hnsw::VEC_DIM] g_centroids;
float[hnsw::VEC_DIM] g_tmp_vec;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong xorshift64(ulong x) {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    return x;
}

fn uint f32_bits(float f) {
    return *(uint*)(&f);
}

fn void synth_vector(ulong* rng, uint cluster, float spread, float* out) {
    float* c = &g_centroids[(usz)(cluster & 15) * (usz)hnsw::VEC_DIM];
    for (uint d = 0; d < hnsw::VEC_DIM; d++) {
        *rng = xorshift64(*rng);
        int q = (int)((*rng >> 16) & 0xFFF) - 2048;
        out[d] = c[d] + ((float)q / 2048.0f) * spread;
    }
}

fn void brute_force_knn(hnsw::HnswIndex* idx, float* q, uint k, heap::DistNode* out_gt) {
    heap::MaxHeap mh;
    mh.clear();
    for (uint i = 0; i < idx.count; i++) {
        float d = hnsw::hnsw_l2_sq_simd(q, idx.vec_ptr(i), hnsw::VEC_DIM);
        if (mh.len < k) {
            mh.push(i, d);
        } else if (d < mh.peek_dist()) {
            mh.pop();
            mh.push(i, d);
        }
    }
    for (int i = (int)k - 1; i >= 0; i--) {
        out_gt[i] = mh.pop();
    }
}

fn ulong benchmark() @export("benchmark") {
    g_index.reset();
    ulong rng = 0x9E3779B97F4A7C15;

    // 1. Generate 16 manifold cluster centroids in 64-D
    for (uint c = 0; c < 16; c++) {
        for (uint d = 0; d < hnsw::VEC_DIM; d++) {
            rng = xorshift64(rng);
            int q = (int)((rng >> 20) & 0xFFF) - 2048;
            g_centroids[(usz)c * (usz)hnsw::VEC_DIM + (usz)d] = (float)q / 1024.0f;
        }
        hnsw::hnsw_normalize_simd(&g_centroids[(usz)c * (usz)hnsw::VEC_DIM], hnsw::VEC_DIM);
    }

    // 2. Insert 768 clustered + boundary vectors into HNSW
    const uint NUM_DB = 768;
    for (uint i = 0; i < NUM_DB; i++) {
        rng = xorshift64(rng);
        uint cluster = (uint)(rng % 16);
        float spread = ((i & 7) == 0) ? 0.55f : 0.22f;
        synth_vector(&rng, cluster, spread, &g_tmp_vec[0]);
        hnsw::hnsw_normalize_simd(&g_tmp_vec[0], hnsw::VEC_DIM);
        g_index.insert_vector(&g_tmp_vec[0], (uint)(rng >> 32));
    }

    ulong hash = 14695981039346656037;
    hash = fnv1a64(hash, (ulong)g_index.count);
    hash = fnv1a64(hash, (ulong)g_index.max_level);
    hash = fnv1a64(hash, g_index.dist_evals);

    // 3. Evaluate 48 k-NN queries (k = 10, efSearch = 48) and verify recall@10 vs brute-force SIMD128
    const uint K = 10;
    const uint NUM_Q = 48;
    uint total_hits = 0;
    heap::DistNode[K] ann_res;
    heap::DistNode[K] gt_res;

    for (uint q = 0; q < NUM_Q; q++) {
        rng = xorshift64(rng);
        uint cluster = q & 15;
        synth_vector(&rng, cluster, 0.30f, &g_tmp_vec[0]);
        hnsw::hnsw_normalize_simd(&g_tmp_vec[0], hnsw::VEC_DIM);

        uint n_ann = g_index.search_knn(&g_tmp_vec[0], K, 48, &ann_res[0]);
        if (n_ann != K) return 0xDEAD0001;

        for (uint i = 1; i < n_ann; i++) {
            if (ann_res[i].dist + 1e-6f < ann_res[i - 1].dist) {
                return 0xDEAD0002;
            }
        }

        brute_force_knn(&g_index, &g_tmp_vec[0], K, &gt_res[0]);
        uint hits = 0;
        for (uint a = 0; a < K; a++) {
            for (uint b = 0; b < K; b++) {
                if (ann_res[a].id == gt_res[b].id) {
                    hits++;
                    break;
                }
            }
        }
        total_hits += hits;

        for (uint i = 0; i < K; i++) {
            hash = fnv1a64(hash, (ulong)ann_res[i].id);
            // Quantize float distance slightly to avoid tiny ULP divergence while hashing structure
            uint qdist = (uint)(ann_res[i].dist * 1048576.0f);
            hash = fnv1a64(hash, (ulong)qdist);
            hash = fnv1a64(hash, (ulong)f32_bits(ann_res[i].dist));
        }
    }

    // Require >= 90% recall@10 across all 48 queries (432 / 480)
    if (total_hits < (NUM_Q * K * 9) / 10) {
        return 0xDEAD1000 | (ulong)total_hits;
    }

    hash = fnv1a64(hash, (ulong)total_hits);
    hash = fnv1a64(hash, g_index.dist_evals);
    return hash;
}
