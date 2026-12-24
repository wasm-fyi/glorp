int cmp_ver(int a0, int a1, int a2, int b0, int b1, int b2) {
    if (a0 != b0) return a0 < b0 ? -1 : 1;
    if (a1 != b1) return a1 < b1 ? -1 : 1;
    if (a2 != b2) return a2 < b2 ? -1 : 1;
    return 0;
}

int parse_u(char *s, int *pos) {
    int p = pos[0];
    int v = 0;
    for (; 1; ) {
        int c = (int)s[p] & 255;
        if (c < 48 || c > 57) break;
        v = v * 10 + (c - 48);
        p++;
    }
    pos[0] = p;
    return v;
}

extern int benchmark() {
    int *pkgs = (int *)2048;
    char *sbuf = (char *)1024;
    int *ppos = (int *)1280;
    int N = 256;
    int seed = 42918273;

    for (int i = 0; i < N; i++) {
        seed = seed * 1664525 + 1013904223;
        int maj = (seed >> 24) & 7;
        int min = (seed >> 18) & 15;
        int pat = (seed >> 12) & 31;

        sbuf[0] = (char)(48 + maj);
        sbuf[1] = (char)46;
        int idx = 2;
        if (min >= 10) {
            sbuf[idx] = (char)(48 + min / 10); idx++;
            sbuf[idx] = (char)(48 + min % 10); idx++;
        } else {
            sbuf[idx] = (char)(48 + min); idx++;
        }
        sbuf[idx] = (char)46; idx++;
        if (pat >= 10) {
            sbuf[idx] = (char)(48 + pat / 10); idx++;
            sbuf[idx] = (char)(48 + pat % 10); idx++;
        } else {
            sbuf[idx] = (char)(48 + pat); idx++;
        }
        sbuf[idx] = (char)0;

        ppos[0] = 0;
        int pmaj = parse_u(sbuf, ppos);
        ppos[0] = ppos[0] + 1;
        int pmin = parse_u(sbuf, ppos);
        ppos[0] = ppos[0] + 1;
        int ppat = parse_u(sbuf, ppos);

        pkgs[i * 3 + 0] = pmaj;
        pkgs[i * 3 + 1] = pmin;
        pkgs[i * 3 + 2] = ppat;
    }

    int digest = 216613626;
    for (int q = 0; q < 64; q++) {
        seed = seed * 1664525 + 1013904223;
        int qmaj = (seed >> 24) & 7;
        int qmin = (seed >> 18) & 15;
        int qpat = (seed >> 12) & 31;
        int mode = q & 1;

        int hi_maj = mode == 0 ? qmaj + 1 : qmaj;
        int hi_min = mode == 0 ? 0 : qmin + 1;
        int hi_pat = 0;

        int cnt = 0;
        int best = -1;
        for (int i = 0; i < N; i++) {
            int a0 = pkgs[i * 3 + 0];
            int a1 = pkgs[i * 3 + 1];
            int a2 = pkgs[i * 3 + 2];
            if (cmp_ver(a0, a1, a2, qmaj, qmin, qpat) >= 0 &&
                cmp_ver(a0, a1, a2, hi_maj, hi_min, hi_pat) < 0) {
                cnt++;
                if (best == -1 || cmp_ver(a0, a1, a2, pkgs[best * 3], pkgs[best * 3 + 1], pkgs[best * 3 + 2]) > 0) {
                    best = i;
                }
            }
        }
        digest = (digest ^ (cnt * 31 + best + 1)) * 16777619;
    }

    return digest;
}
