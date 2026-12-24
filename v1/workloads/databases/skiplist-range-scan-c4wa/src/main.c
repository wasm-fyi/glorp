extern int benchmark() {
    int *keys = (int *)1024;
    int *vals = (int *)2048;
    int *next = (int *)4096;
    int *upd = (int *)12288;
    int max_lvl = 6;
    int n_nodes = 1;
    int i;
    int lvl;
    int cur;
    int nxt;
    int k;
    int v;
    int nlvl;
    int q;
    int lo;
    int hi;
    int rsum;
    int rng = 918273645;
    int checksum = 1122867;

    keys[0] = -2147483647;
    vals[0] = 0;
    for (lvl = 0; lvl < max_lvl; lvl = lvl + 1) {
        next[lvl] = -1;
    }

    for (i = 0; i < 180; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        k = (int)((rng >> 16) & 4095);
        v = (int)((rng >> 8) & 255) + 1;

        cur = 0;
        for (lvl = max_lvl - 1; lvl >= 0; lvl = lvl - 1) {
            for (; ; ) {
                nxt = next[cur * max_lvl + lvl];
                if (nxt < 0 || keys[nxt] >= k) {
                    break;
                }
                cur = nxt;
            }
            upd[lvl] = cur;
        }

        nxt = next[cur * max_lvl];
        if (nxt >= 0 && keys[nxt] == k) {
            vals[nxt] = vals[nxt] + v;
        } else {
            nlvl = 1;
            rng = rng * 1664525 + 1013904223;
            for (; nlvl < max_lvl && ((rng >> (nlvl + 16)) & 1) == 0; ) {
                nlvl = nlvl + 1;
            }
            keys[n_nodes] = k;
            vals[n_nodes] = v;
            for (lvl = 0; lvl < max_lvl; lvl = lvl + 1) {
                next[n_nodes * max_lvl + lvl] = -1;
            }
            for (lvl = 0; lvl < nlvl; lvl = lvl + 1) {
                next[n_nodes * max_lvl + lvl] = next[upd[lvl] * max_lvl + lvl];
                next[upd[lvl] * max_lvl + lvl] = n_nodes;
            }
            n_nodes = n_nodes + 1;
        }
    }

    for (q = 0; q < 32; q = q + 1) {
        lo = q * 110;
        hi = lo + 450;
        cur = 0;
        for (lvl = max_lvl - 1; lvl >= 0; lvl = lvl - 1) {
            for (; ; ) {
                nxt = next[cur * max_lvl + lvl];
                if (nxt < 0 || keys[nxt] >= lo) {
                    break;
                }
                cur = nxt;
            }
        }
        cur = next[cur * max_lvl];
        rsum = 0;
        for (; cur >= 0 && keys[cur] <= hi; ) {
            rsum = rsum + vals[cur];
            cur = next[cur * max_lvl];
        }
        checksum = (checksum * 16777619) ^ rsum;
    }
    return checksum ^ (n_nodes * 131);
}
