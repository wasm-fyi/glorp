int wal_crc(int *rec, int len) {
    int c = -1;
    int i;
    int b;
    for (i = 0; i < len; i++) {
        c = c ^ rec[i];
        for (b = 0; b < 8; b++) {
            if (c & 1) c = ((c >> 1) & 2147483647) ^ -306674912;
            else c = (c >> 1) & 2147483647;
        }
    }
    return c;
}

extern int benchmark() {
    int *wal = (int *)1024;
    int *pool = (int *)32768;
    int *page_lsn = (int *)49152;
    int num_pages = 64;
    int page_words = 16;
    int round;
    int seed = 10293847;
    int acc = -2128831035;

    for (round = 0; round < 16; round++) {
        int i;
        int wpos = 0;
        int lsn = 1;
        int rpos = 0;
        int replayed = 0;

        for (i = 0; i < num_pages * page_words; i++) pool[i] = 0;
        for (i = 0; i < num_pages; i++) page_lsn[i] = 0;

        for (i = 0; i < 320; i++) {
            int pid;
            int off;
            int val;
            int commit_flag;
            seed = seed * 1664525 + 1013904223;
            pid = (seed >> 16) & 63;
            seed = seed * 1664525 + 1013904223;
            off = (seed >> 16) & 15;
            seed = seed * 1664525 + 1013904223;
            val = (seed >> 8) & 65535;
            commit_flag = ((i % 13) == 0) ? 0 : 1;

            wal[wpos + 0] = lsn;
            wal[wpos + 1] = pid;
            wal[wpos + 2] = off;
            wal[wpos + 3] = val;
            wal[wpos + 4] = commit_flag;
            wal[wpos + 5] = wal_crc(wal + wpos, 5);
            if ((i % 29) == 0) {
                wal[wpos + 5] = wal[wpos + 5] ^ 1;
            }
            wpos += 6;
            lsn++;
        }

        for (; rpos < wpos; rpos += 6) {
            int expected = wal_crc(wal + rpos, 5);
            if (expected != wal[rpos + 5]) continue;
            if (wal[rpos + 4] == 0) continue;
            int r_lsn = wal[rpos + 0];
            int pid = wal[rpos + 1];
            int off = wal[rpos + 2];
            int val = wal[rpos + 3];
            if (r_lsn > page_lsn[pid]) {
                pool[pid * page_words + off] = val;
                page_lsn[pid] = r_lsn;
                replayed++;
            }
        }

        for (i = 0; i < num_pages * page_words; i += 4) {
            acc = (acc ^ (pool[i] + pool[i + 1])) * 16777619;
        }
        acc = (acc ^ replayed) * 16777619;
    }
    return acc;
}
