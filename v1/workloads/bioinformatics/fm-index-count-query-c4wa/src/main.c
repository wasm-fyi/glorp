int cmp_rot(int *text, int n, int a, int b) {
    int i;
    int ca;
    int cb;
    for (i = 0; i < n; i = i + 1) {
        ca = text[(a + i) % n];
        cb = text[(b + i) % n];
        if (ca != cb) {
            return ca - cb;
        }
    }
    return 0;
}

void sort_sa(int *text, int *sa, int n) {
    int gap;
    int i;
    int j;
    int tmp;
    for (i = 0; i < n; i = i + 1) {
        sa[i] = i;
    }
    for (gap = n >> 1; gap > 0; gap = gap >> 1) {
        for (i = gap; i < n; i = i + 1) {
            tmp = sa[i];
            j = i;
            for (; j >= gap && cmp_rot(text, n, sa[j - gap], tmp) > 0; ) {
                sa[j] = sa[j - gap];
                j = j - gap;
            }
            sa[j] = tmp;
        }
    }
}

extern int benchmark() {
    int *text = (int *)1024;
    int *sa = (int *)2048;
    int *bwt = (int *)3072;
    int *c_tab = (int *)4096;
    int *occ = (int *)4224;
    int *pat = (int *)8192;
    int n = 128;
    int i;
    int s;
    int q;
    int plen;
    int l;
    int r;
    int ch;
    int rng = 608135816;
    int checksum = 1779033703;

    for (i = 0; i < n - 1; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        text[i] = (int)((rng >> 28) & 3) + 1;
    }
    text[n - 1] = 0;

    sort_sa(text, sa, n);

    for (s = 0; s < 5; s = s + 1) {
        c_tab[s] = 0;
        occ[s * (n + 1)] = 0;
    }
    for (i = 0; i < n; i = i + 1) {
        ch = text[(sa[i] + n - 1) % n];
        bwt[i] = ch;
        c_tab[ch] = c_tab[ch] + 1;
        for (s = 0; s < 5; s = s + 1) {
            occ[s * (n + 1) + i + 1] = occ[s * (n + 1) + i];
            if (ch == s) { occ[s * (n + 1) + i + 1] = occ[s * (n + 1) + i + 1] + 1; }
        }
    }
    s = 0;
    for (i = 0; i < 5; i = i + 1) {
        ch = c_tab[i];
        c_tab[i] = s;
        s = s + ch;
    }

    for (q = 0; q < 64; q = q + 1) {
        plen = 2 + (q & 3);
        for (i = 0; i < plen; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            pat[i] = (int)((rng >> 28) & 3) + 1;
        }
        l = 0;
        r = n;
        for (i = plen - 1; i >= 0; i = i - 1) {
            ch = pat[i];
            l = c_tab[ch] + occ[ch * (n + 1) + l];
            r = c_tab[ch] + occ[ch * (n + 1) + r];
            if (l >= r) {
                break;
            }
        }
        checksum = (checksum * 16777619) ^ ((r - l) * 257 + l);
    }
    return checksum;
}
