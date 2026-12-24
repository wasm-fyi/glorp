extern int benchmark() {
    int *child = (int *)1024;
    int *sub_cnt = (int *)34816;
    int *end_cnt = (int *)38912;
    int max_nodes = 1024;
    int alpha = 8;

    for (int i = 0; i < max_nodes * alpha; i++) child[i] = -1;
    for (int i = 0; i < max_nodes; i++) {
        sub_cnt[i] = 0;
        end_cnt[i] = 0;
    }

    int next_node = 1;
    int seed = 55119933;

    for (int w = 0; w < 640; w++) {
        seed = seed * 1664525 + 1013904223;
        int len = 3 + ((seed >> 20) & 5);
        int cur = 0;
        sub_cnt[0] = sub_cnt[0] + 1;
        int ok = 1;
        for (int p = 0; p < len; p++) {
            seed = seed * 1664525 + 1013904223;
            int sym = (seed >> 18) & 7;
            if (p < 2) sym = sym & 3;
            int slot = cur * alpha + sym;
            int nxt = child[slot];
            if (nxt == -1) {
                if (next_node >= max_nodes) {
                    ok = 0;
                    break;
                }
                nxt = next_node;
                next_node++;
                child[slot] = nxt;
            }
            cur = nxt;
            sub_cnt[cur] = sub_cnt[cur] + 1;
        }
        if (ok) {
            end_cnt[cur] = end_cnt[cur] + 1;
        }
    }

    int acc = 19;
    int qseed = 55119933;
    for (int q = 0; q < 300; q++) {
        qseed = qseed * 1664525 + 1013904223;
        int len = 1 + ((qseed >> 20) & 3);
        int cur = 0;
        for (int p = 0; p < len; p++) {
            qseed = qseed * 1664525 + 1013904223;
            int sym = (qseed >> 18) & 7;
            if (p < 2) sym = sym & 3;
            int nxt = child[cur * alpha + sym];
            if (nxt == -1) {
                cur = -1;
                break;
            }
            cur = nxt;
        }
        if (cur != -1) {
            acc = acc * 37 + sub_cnt[cur] * 3 + end_cnt[cur];
        } else {
            acc = acc * 37 + 1;
        }
    }

    return acc ^ (next_node * 65537);
}
