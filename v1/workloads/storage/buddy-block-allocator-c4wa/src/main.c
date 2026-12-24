int buddy_alloc(int *tree, int total_leaves, int req_size) {
    int idx = 1;
    int node_size = total_leaves;
    int off = 0;
    if (tree[1] < req_size) return -1;

    for (; node_size > req_size; ) {
        int left = idx << 1;
        int right = left + 1;
        node_size = node_size >> 1;
        if (tree[left] >= req_size) {
            idx = left;
        } else {
            idx = right;
            off += node_size;
        }
    }
    tree[idx] = 0;
    for (; idx > 1; ) {
        int p = idx >> 1;
        int lv = tree[p << 1];
        int rv = tree[(p << 1) + 1];
        tree[p] = lv > rv ? lv : rv;
        idx = p;
    }
    return off;
}

int buddy_free(int *tree, int total_leaves, int off, int size) {
    int idx = (total_leaves + off) / size;
    int node_size = size;
    tree[idx] = node_size;
    for (; idx > 1; ) {
        int p = idx >> 1;
        int lv = tree[p << 1];
        int rv = tree[(p << 1) + 1];
        node_size = node_size << 1;
        if (lv + rv == node_size) {
            tree[p] = node_size;
        } else {
            tree[p] = lv > rv ? lv : rv;
        }
        idx = p;
    }
    return 0;
}

extern int benchmark() {
    int *tree = (int *)1024;
    int *alloc_off = (int *)8192;
    int *alloc_sz = (int *)12288;
    int leaves = 512;
    int i;
    int step;
    int seed = 19283746;
    int acc = -2128831035;

    int sz = leaves << 1;
    for (i = 1; i < leaves * 2; i++) {
        if ((i & (i - 1)) == 0) sz = sz >> 1;
        tree[i] = sz;
    }
    for (i = 0; i < 128; i++) {
        alloc_off[i] = -1;
        alloc_sz[i] = 0;
    }

    for (step = 0; step < 2048; step++) {
        int slot;
        seed = seed * 1664525 + 1013904223;
        slot = (seed >> 16) & 127;
        if (alloc_off[slot] >= 0) {
            buddy_free(tree, leaves, alloc_off[slot], alloc_sz[slot]);
            alloc_off[slot] = -1;
            alloc_sz[slot] = 0;
        } else {
            int order;
            int req;
            int off;
            seed = seed * 1664525 + 1013904223;
            order = (seed >> 16) & 5;
            req = 1 << order;
            off = buddy_alloc(tree, leaves, req);
            if (off >= 0) {
                alloc_off[slot] = off;
                alloc_sz[slot] = req;
                acc = (acc ^ (off * 31 + req)) * 16777619;
            }
        }
    }
    acc = (acc ^ tree[1]) * 16777619;
    return acc;
}
