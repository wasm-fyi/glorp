extern int benchmark() {
    int *ht_key = (int *)1024;
    int *ht_grp = (int *)4096;
    int *ht_wt = (int *)7168;
    int *grp_sum = (int *)10240;
    int cap = 512;
    int mask = 511;
    int i;
    int slot;
    int k;
    int grp;
    int wt;
    int amt;
    int hits = 0;
    int rng = 551122334;
    int checksum = 305419896;

    for (i = 0; i < cap; i = i + 1) {
        ht_key[i] = -1;
        ht_grp[i] = 0;
        ht_wt[i] = 0;
    }
    for (i = 0; i < 64; i = i + 1) {
        grp_sum[i] = 0;
    }

    for (i = 0; i < 256; i = i + 1) {
        k = (i * 13 + 7) & 1023;
        rng = rng * 1664525 + 1013904223;
        grp = (int)((rng >> 24) & 63);
        wt = (int)((rng >> 16) & 15) + 1;
        slot = (int)((((int)k) * (-1640531535)) >> 23) & mask;
        for (; ht_key[slot] != -1 && ht_key[slot] != k; ) {
            slot = (slot + 1) & mask;
        }
        ht_key[slot] = k;
        ht_grp[slot] = grp;
        ht_wt[slot] = wt;
    }

    for (i = 0; i < 2048; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        k = (int)((rng >> 18) & 1023);
        amt = (int)((rng >> 10) & 255) + 1;
        slot = (int)((((int)k) * (-1640531535)) >> 23) & mask;
        for (; ht_key[slot] != -1; ) {
            if (ht_key[slot] == k) {
                grp_sum[ht_grp[slot]] = grp_sum[ht_grp[slot]] + amt * ht_wt[slot];
                hits = hits + 1;
                break;
            }
            slot = (slot + 1) & mask;
        }
    }

    for (i = 0; i < 64; i = i + 1) {
        checksum = (checksum * 16777619) ^ grp_sum[i];
    }
    return checksum ^ (hits * 997);
}
