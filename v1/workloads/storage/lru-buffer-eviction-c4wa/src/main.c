extern int benchmark() {
    int *page_id = (int *)1024;
    int *prev = (int *)2048;
    int *next = (int *)3072;
    int *hash_slot = (int *)4096;
    int frames = 64;
    int max_pages = 256;
    int head = 0;
    int tail = 63;
    int i;
    int op;
    int hits = 0;
    int evicts = 0;
    int seed = 56473829;
    int acc = -2128831035;

    for (i = 0; i < max_pages; i++) hash_slot[i] = -1;
    for (i = 0; i < frames; i++) {
        page_id[i] = -1;
        prev[i] = i - 1;
        next[i] = (i == frames - 1) ? -1 : i + 1;
    }

    for (op = 0; op < 4096; op++) {
        int r1;
        int r2;
        int pid;
        int f;

        seed = seed * 1664525 + 1013904223;
        r1 = (seed >> 16) & 255;
        seed = seed * 1664525 + 1013904223;
        r2 = (seed >> 16) & 255;
        pid = (r1 * r2) >> 8;

        f = hash_slot[pid];
        if (f >= 0) {
            hits++;
            if (f != head) {
                int p = prev[f];
                int n = next[f];
                if (p >= 0) next[p] = n;
                if (n >= 0) prev[n] = p;
                if (f == tail) tail = p;
                prev[f] = -1;
                next[f] = head;
                prev[head] = f;
                head = f;
            }
        } else {
            int victim = tail;
            int old_pid = page_id[victim];
            if (old_pid >= 0) {
                hash_slot[old_pid] = -1;
                evicts++;
            }
            page_id[victim] = pid;
            hash_slot[pid] = victim;
            if (victim != head) {
                int p = prev[victim];
                if (p >= 0) next[p] = -1;
                tail = p;
                prev[victim] = -1;
                next[victim] = head;
                prev[head] = victim;
                head = victim;
            }
        }
        if ((op & 31) == 0) {
            acc = (acc ^ (hits * 31 + evicts * 17 + page_id[head])) * 16777619;
        }
    }
    acc = (acc ^ (hits * 131 + evicts)) * 16777619;
    return acc;
}
