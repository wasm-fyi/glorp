int insert_into_leaf(int *keys, int *cnt, int *next_leaf, int page, int key, int *num_pages) {
    int cap = 16;
    int n = cnt[page];
    int *base = keys + page * 16;
    int pos = n;
    int i;

    for (; pos > 0 && base[pos - 1] > key; pos--) {
        if (pos < cap) base[pos] = base[pos - 1];
    }
    if (n < cap) {
        base[pos] = key;
        cnt[page] = n + 1;
        return 0;
    }

    int new_page = num_pages[0];
    int *nbase = keys + new_page * 16;
    int mid = cap >> 1;
    int last_k = key;

    if (pos < cap) {
        last_k = base[cap - 1];
        for (i = cap - 1; i > pos; i--) {
            base[i] = base[i - 1];
        }
        base[pos] = key;
    }

    for (i = mid; i < cap; i++) {
        nbase[i - mid] = base[i];
    }
    nbase[cap - mid] = last_k;
    cnt[page] = mid;
    cnt[new_page] = cap - mid + 1;
    next_leaf[new_page] = next_leaf[page];
    next_leaf[page] = new_page;
    num_pages[0] = new_page + 1;
    return 1;
}

extern int benchmark() {
    int *keys = (int *)1024;
    int *cnt = (int *)20000;
    int *next_leaf = (int *)24000;
    int *num_pages = (int *)28000;
    int round;
    int seed = 44556677;
    int acc = -2128831035;

    for (round = 0; round < 16; round++) {
        int i;
        int splits = 0;
        int cur;
        num_pages[0] = 1;
        cnt[0] = 0;
        next_leaf[0] = -1;

        for (i = 0; i < 420; i++) {
            int k;
            int p = 0;
            if ((round & 1) == 0) {
                k = i * 7 + (i & 3);
            } else {
                seed = seed * 1664525 + 1013904223;
                k = (seed >> 16) & 32767;
            }
            for (; next_leaf[p] != -1; ) {
                int np = next_leaf[p];
                if (keys[np * 16] <= k) {
                    p = np;
                } else {
                    break;
                }
            }
            splits += insert_into_leaf(keys, cnt, next_leaf, p, k, num_pages);
        }

        cur = 0;
        for (; cur != -1; cur = next_leaf[cur]) {
            int n = cnt[cur];
            acc = (acc ^ (n * 131 + keys[cur * 16] + keys[cur * 16 + n - 1])) * 16777619;
        }
        acc = (acc ^ (splits + num_pages[0])) * 16777619;
    }
    return acc;
}
