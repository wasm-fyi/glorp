module glorp::main;

import glorp::rstar;

alias Float4 = float[<4>];

const uint NUM_ITEMS = 420;

rstar::RStarTree g_tree;
rstar::Mbr[NUM_ITEMS] g_boxes;
bool[NUM_ITEMS] g_active;

fn ulong fnv1a64(ulong h, ulong v) @inline {
    ulong x = h;
    ulong w = v;
    for (int i = 0; i < 8; i++) {
        x = (x ^ (w & 0xFFul)) * 1099511628211ul;
        w >>= 8;
    }
    return x;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15ul;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ul;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebul;
    return z ^ (z >> 31);
}

fn float rand_unit(ulong* state) @inline {
    ulong r = splitmix64(state);
    return (float)(r & 0xFFFFFul) * (1.0f / 1048576.0f);
}

fn ulong benchmark() @export("benchmark") {
    rstar::tree_init(&g_tree);
    ulong rng = 0x243f6a8885a308d3ul;
    ulong digest = 14695981039346656037ul;

    // 1. Insert 420 clustered + uniform 3D spatial bounding boxes
    for (uint i = 0; i < NUM_ITEMS; i++) {
        float cx;
        float cy;
        float cz;
        if (i % 4 == 0) {
            // Clustered hotspots
            uint cluster = (i / 4) % 5;
            cx = 10.0f + (float)cluster * 18.0f + rand_unit(&rng) * 6.0f;
            cy = 15.0f + (float)(cluster * 7 % 11) * 8.0f + rand_unit(&rng) * 6.0f;
            cz = 5.0f + (float)(cluster * 3 % 7) * 10.0f + rand_unit(&rng) * 5.0f;
        } else {
            cx = rand_unit(&rng) * 100.0f;
            cy = rand_unit(&rng) * 100.0f;
            cz = rand_unit(&rng) * 100.0f;
        }
        float wx = 0.5f + rand_unit(&rng) * 4.5f;
        float wy = 0.5f + rand_unit(&rng) * 4.5f;
        float wz = 0.5f + rand_unit(&rng) * 4.5f;
        g_boxes[i] = rstar::mbr_make(cx, cy, cz, cx + wx, cy + wy, cz + wz);
        g_active[i] = true;
        rstar::insert_item(&g_tree, g_boxes[i], i);
    }

    if (!rstar::verify_tree(&g_tree)) {
        return 0xDEAD0001ul;
    }

    digest = fnv1a64(digest, g_tree.root_level);
    digest = fnv1a64(digest, g_tree.node_count);
    digest = fnv1a64(digest, g_tree.split_count);
    digest = fnv1a64(digest, g_tree.reinsert_count);

    // 2. Delete ~90 items to exercise underflow & orphan reinsertion
    for (uint i = 0; i < NUM_ITEMS; i += 5) {
        if (!rstar::delete_item(&g_tree, g_boxes[i], i)) {
            return 0xDEAD0002ul | i;
        }
        g_active[i] = false;
    }

    if (!rstar::verify_tree(&g_tree)) {
        return 0xDEAD0003ul;
    }
    digest = fnv1a64(digest, g_tree.item_count);
    digest = fnv1a64(digest, g_tree.node_count);

    // 3. Verify 3D window range queries against brute-force reference
    uint[NUM_ITEMS] found_ids;
    for (uint q = 0; q < 24; q++) {
        float x0 = rand_unit(&rng) * 85.0f;
        float y0 = rand_unit(&rng) * 85.0f;
        float z0 = rand_unit(&rng) * 85.0f;
        rstar::Mbr qbox = rstar::mbr_make(x0, y0, z0, x0 + 22.0f, y0 + 22.0f, z0 + 22.0f);

        uint got_cnt = rstar::range_query(&g_tree, qbox, &found_ids[0], NUM_ITEMS);
        uint ref_cnt = 0;
        uint ref_xor = 0;
        for (uint i = 0; i < NUM_ITEMS; i++) {
            if (g_active[i] && rstar::mbr_intersects(g_boxes[i], qbox)) {
                ref_cnt++;
                ref_xor ^= (i + 1) * 2654435761u;
            }
        }
        if (got_cnt != ref_cnt) {
            return 0xDEAD0010ul | q;
        }
        uint got_xor = 0;
        for (uint j = 0; j < got_cnt; j++) {
            got_xor ^= (found_ids[j] + 1) * 2654435761u;
        }
        if (got_xor != ref_xor) {
            return 0xDEAD0020ul | q;
        }
        digest = fnv1a64(digest, got_cnt);
        digest = fnv1a64(digest, got_xor);
    }

    // 4. Verify k-NN queries (k = 5) against brute-force minimum distance
    uint[8] knn_ids;
    float[8] knn_dists;
    for (uint q = 0; q < 12; q++) {
        Float4 pt = { rand_unit(&rng) * 100.0f, rand_unit(&rng) * 100.0f, rand_unit(&rng) * 100.0f, 0.0f };
        uint got_k = rstar::knn_query(&g_tree, pt, 5, &knn_ids[0], &knn_dists[0]);
        if (got_k != 5) return 0xDEAD0030ul | q;

        // Find brute-force 5th smallest distance
        float[5] top5;
        for (uint t = 0; t < 5; t++) top5[t] = 1e35f;
        for (uint i = 0; i < NUM_ITEMS; i++) {
            if (!g_active[i]) continue;
            float d = rstar::mbr_mindist_sq(g_boxes[i], pt);
            for (uint t = 0; t < 5; t++) {
                if (d < top5[t]) {
                    for (uint s = 4; s > t; s--) top5[s] = top5[s - 1];
                    top5[t] = d;
                    break;
                }
            }
        }
        for (uint t = 0; t < 5; t++) {
            float diff = knn_dists[t] - top5[t];
            if (diff < 0.0f) diff = -diff;
            if (diff > 1e-4f) {
                return 0xDEAD0040ul | (ulong)(q << 4) | (ulong)t;
            }
            digest = fnv1a64(digest, (ulong)knn_ids[t]);
            digest = fnv1a64(digest, (ulong)(uint)(knn_dists[t] * 1000.0f));
        }
    }

    return digest;
}
