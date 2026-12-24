extern int benchmark() {
    char *in = (char *)1024;
    char *ring = (char *)4096;
    int *tok_type = (int *)5120;
    int *tok_a = (int *)10240;
    int *tok_b = (int *)15360;
    int n = 1024;
    int win = 128;
    int i;
    int j;
    int pos = 0;
    int rpos = 0;
    int tcnt = 0;
    int best_len;
    int best_off;
    int mlen;
    int off;
    int cand_idx;
    int rng = 2005440938;
    int checksum = 1013904242;

    for (i = 0; i < n; i = i + 1) {
        if ((i & 15) < 10) {
            in[i] = (char)((i & 15) * 7 + ((i >> 6) & 3));
        } else {
            rng = rng * 1664525 + 1013904223;
            in[i] = (char)((rng >> 24) & 31);
        }
    }
    for (i = 0; i < win; i = i + 1) {
        ring[i] = 0;
    }

    for (; pos < n; ) {
        best_len = 0;
        best_off = 0;
        for (off = 1; off <= win && off <= pos; off = off + 1) {
            mlen = 0;
            for (; mlen < 18 && pos + mlen < n; ) {
                cand_idx = (rpos - off + mlen) & 127;
                if (ring[cand_idx] != in[pos + mlen]) {
                    break;
                }
                mlen = mlen + 1;
            }
            if (mlen > best_len) {
                best_len = mlen;
                best_off = off;
            }
        }
        if (best_len >= 3) {
            tok_type[tcnt] = 1;
            tok_a[tcnt] = best_off;
            tok_b[tcnt] = best_len;
            tcnt = tcnt + 1;
            for (j = 0; j < best_len; j = j + 1) {
                ring[rpos] = in[pos + j];
                rpos = (rpos + 1) & 127;
            }
            pos = pos + best_len;
        } else {
            tok_type[tcnt] = 0;
            tok_a[tcnt] = (int)in[pos];
            tok_b[tcnt] = 0;
            tcnt = tcnt + 1;
            ring[rpos] = in[pos];
            rpos = (rpos + 1) & 127;
            pos = pos + 1;
        }
    }

    for (i = 0; i < tcnt; i = i + 1) {
        checksum = (checksum * 16777619) ^ ((tok_type[i] << 16) | (tok_a[i] << 5) | tok_b[i]);
    }
    return checksum ^ (tcnt * 997);
}
