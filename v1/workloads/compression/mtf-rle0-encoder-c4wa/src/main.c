extern int benchmark() {
    int *input = (int *)1024;
    int *mtf_tab = (int *)6144;
    int *mtf_out = (int *)7168;
    int *rle_out = (int *)12288;
    int n = 1024;
    int alpha = 32;
    int i;
    int j;
    int sym;
    int pos;
    int out_len = 0;
    int zrun = 0;
    int r;
    int rng = 324478056;
    int checksum = 1541459225;

    for (i = 0; i < alpha; i = i + 1) {
        mtf_tab[i] = i;
    }
    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        if (((rng >> 24) & 7) < 5) {
            input[i] = (i >> 5) & 3;
        } else {
            input[i] = (int)((rng >> 20) & 31);
        }
    }

    for (i = 0; i < n; i = i + 1) {
        sym = input[i];
        pos = 0;
        for (; pos < alpha && mtf_tab[pos] != sym; ) {
            pos = pos + 1;
        }
        mtf_out[i] = pos;
        for (j = pos; j > 0; j = j - 1) {
            mtf_tab[j] = mtf_tab[j - 1];
        }
        mtf_tab[0] = sym;
    }

    for (i = 0; i < n; i = i + 1) {
        if (mtf_out[i] == 0) {
            zrun = zrun + 1;
        } else {
            if (zrun > 0) {
                r = zrun;
                for (; r > 0; ) {
                    r = r - 1;
                    rle_out[out_len] = r & 1;
                    out_len = out_len + 1;
                    r = r >> 1;
                }
                zrun = 0;
            }
            rle_out[out_len] = mtf_out[i] + 1;
            out_len = out_len + 1;
        }
    }
    if (zrun > 0) {
        r = zrun;
        for (; r > 0; ) {
            r = r - 1;
            rle_out[out_len] = r & 1;
            out_len = out_len + 1;
            r = r >> 1;
        }
    }

    for (i = 0; i < out_len; i = i + 1) {
        checksum = (checksum * 16777619) ^ (rle_out[i] + i);
    }
    return checksum ^ (out_len * 131);
}
