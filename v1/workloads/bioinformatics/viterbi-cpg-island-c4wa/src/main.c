extern int benchmark() {
    int *seq = (int *)1024;
    int *bp = (int *)6144;
    int *emit0 = (int *)16384;
    int *emit1 = (int *)16512;
    int n = 1024;
    int i;
    int s;
    int prev;
    int cur;
    int p0;
    int p1;
    int n0;
    int n1;
    int c00;
    int c10;
    int c01;
    int c11;
    int st;
    int island_bases = 0;
    int rng = (-559038737);
    int checksum = 422065990;

    for (i = 0; i < 16; i = i + 1) {
        emit0[i] = -140;
        emit1[i] = -150;
    }
    emit0[0] = -110;
    emit0[15] = -110;
    emit0[6] = -240;
    emit1[5] = -100;
    emit1[6] = -60;
    emit1[9] = -100;
    emit1[10] = -95;

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        if ((i >= 180 && i < 320) || (i >= 640 && i < 790)) {
            if (((rng >> 24) & 7) < 5) {
                seq[i] = 1 + (int)((rng >> 20) & 1);
            } else {
                seq[i] = (int)((rng >> 20) & 3);
            }
        } else {
            seq[i] = (int)((rng >> 24) & 3);
        }
    }

    p0 = -10;
    p1 = -120;
    bp[0] = 0;
    bp[1] = 0;

    for (i = 1; i < n; i = i + 1) {
        prev = seq[i - 1];
        cur = seq[i];
        s = (prev << 2) | cur;

        c00 = p0 - 5 + emit0[s];
        c10 = p1 - 35 + emit0[s];
        if (c00 >= c10) {
            n0 = c00;
            bp[i * 2] = 0;
        } else {
            n0 = c10;
            bp[i * 2] = 1;
        }

        c01 = p0 - 45 + emit1[s];
        c11 = p1 - 8 + emit1[s];
        if (c01 >= c11) {
            n1 = c01;
            bp[i * 2 + 1] = 0;
        } else {
            n1 = c11;
            bp[i * 2 + 1] = 1;
        }

        p0 = n0;
        p1 = n1;
    }

    st = 0;
    if (p1 > p0) {
        st = 1;
    }
    for (i = n - 1; i >= 0; i = i - 1) {
        island_bases = island_bases + st;
        checksum = (checksum * 33) ^ (st + (i & 15));
        st = bp[i * 2 + st];
    }
    checksum = checksum ^ (island_bases * 1009 + p0 + p1);
    return checksum;
}
