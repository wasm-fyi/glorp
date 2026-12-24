extern int benchmark() {
    int *a_ent = (int *)1024;
    int *a_hp = (int *)2048;
    int *a_en = (int *)3072;
    int *b_ent = (int *)4096;
    int *b_hp = (int *)5120;
    int *b_en = (int *)6144;
    int *b_sh = (int *)7168;
    int la = 128;
    int lb = 64;
    int i;
    int r;
    int last;
    int moves = 0;
    int rng = 852963741;
    int checksum = 264575131;

    for (i = 0; i < la; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        a_ent[i] = i;
        a_hp[i] = 50 + ((rng >> 16) & 63);
        a_en[i] = (rng >> 8) & 63;
    }
    for (i = 0; i < lb; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        b_ent[i] = 128 + i;
        b_hp[i] = 60 + ((rng >> 16) & 63);
        b_en[i] = 40 + ((rng >> 8) & 63);
        b_sh[i] = 20 + ((rng >> 4) & 31);
    }

    for (r = 0; r < 64; r = r + 1) {
        i = 0;
        for (; i < la; ) {
            a_en[i] = a_en[i] + 7;
            a_hp[i] = a_hp[i] - 1;
            if (a_en[i] >= 80 && lb < 256) {
                b_ent[lb] = a_ent[i];
                b_hp[lb] = a_hp[i];
                b_en[lb] = a_en[i] - 40;
                b_sh[lb] = 35;
                lb = lb + 1;
                last = la - 1;
                a_ent[i] = a_ent[last];
                a_hp[i] = a_hp[last];
                a_en[i] = a_en[last];
                la = last;
                moves = moves + 1;
            } else {
                i = i + 1;
            }
        }

        i = 0;
        for (; i < lb; ) {
            b_sh[i] = b_sh[i] - 4;
            b_hp[i] = b_hp[i] + 1;
            if (b_sh[i] <= 0 && la < 256) {
                a_ent[la] = b_ent[i];
                a_hp[la] = b_hp[i];
                a_en[la] = b_en[i];
                la = la + 1;
                last = lb - 1;
                b_ent[i] = b_ent[last];
                b_hp[i] = b_hp[last];
                b_en[i] = b_en[last];
                b_sh[i] = b_sh[last];
                lb = last;
                moves = moves + 1;
            } else {
                i = i + 1;
            }
        }
    }

    for (i = 0; i < la; i = i + 1) {
        checksum = (checksum * 16777619) ^ (a_ent[i] * 31 + a_hp[i] * 7 + a_en[i]);
    }
    for (i = 0; i < lb; i = i + 1) {
        checksum = (checksum * 16777619) ^ (b_ent[i] * 37 + b_hp[i] * 11 + b_sh[i]);
    }
    return checksum ^ (moves * 997 + la * 13 + lb);
}
