int hash_slice(char *buf, int lo, int hi) {
    for (; lo < hi && ((int)buf[lo] == 32 || (int)buf[lo] == 9); ) lo++;
    for (; hi > lo && ((int)buf[hi - 1] == 32 || (int)buf[hi - 1] == 9); ) hi--;
    int h = 5381;
    for (int i = lo; i < hi; i++) {
        h = ((h << 5) + h) ^ ((int)buf[i] & 255);
    }
    return h;
}

extern int benchmark() {
    char *buf = (char *)1024;
    int seed = 55667788;
    int digest = 216613626;

    for (int r = 0; r < 14; r++) {
        int pos = 0;
        for (int sec = 0; sec < 6; sec++) {
            buf[pos] = (char)35; pos++;
            buf[pos] = (char)32; pos++;
            buf[pos] = (char)99; pos++;
            buf[pos] = (char)10; pos++;

            buf[pos] = (char)91; pos++;
            buf[pos] = (char)115; pos++;
            buf[pos] = (char)(48 + sec); pos++;
            buf[pos] = (char)93; pos++;
            buf[pos] = (char)10; pos++;

            for (int kv = 0; kv < 8; kv++) {
                seed = seed * 1664525 + 1013904223;
                buf[pos] = (char)32; pos++;
                buf[pos] = (char)(107 + (kv & 7)); pos++;
                buf[pos] = (char)(48 + ((seed >> 20) & 7)); pos++;
                buf[pos] = (char)32; pos++;
                buf[pos] = (char)61; pos++;
                buf[pos] = (char)32; pos++;
                buf[pos] = (char)(48 + ((seed >> 16) & 7)); pos++;
                buf[pos] = (char)(48 + ((seed >> 12) & 7)); pos++;
                if ((kv & 1) == 0) {
                    buf[pos] = (char)32; pos++;
                    buf[pos] = (char)59; pos++;
                    buf[pos] = (char)120; pos++;
                }
                buf[pos] = (char)10; pos++;
            }
        }

        int sec_hash = 1;
        int kv_cnt = 0;
        int line_start = 0;
        for (int i = 0; i <= pos; i++) {
            if (i == pos || (int)buf[i] == 10) {
                int lo = line_start;
                int hi = i;
                for (int j = lo; j < hi; j++) {
                    int c = (int)buf[j] & 255;
                    if (c == 35 || c == 59) {
                        hi = j;
                        break;
                    }
                }
                for (; lo < hi && (int)buf[lo] == 32; ) lo++;
                for (; hi > lo && (int)buf[hi - 1] == 32; ) hi--;

                if (lo < hi) {
                    if ((int)buf[lo] == 91 && (int)buf[hi - 1] == 93) {
                        sec_hash = hash_slice(buf, lo + 1, hi - 1);
                    } else {
                        int eq = -1;
                        for (int j = lo; j < hi; j++) {
                            if ((int)buf[j] == 61) {
                                eq = j;
                                break;
                            }
                        }
                        if (eq > lo) {
                            int kh = hash_slice(buf, lo, eq);
                            int vh = hash_slice(buf, eq + 1, hi);
                            digest = (digest ^ (sec_hash + kh * 3 + vh * 7)) * 16777619;
                            kv_cnt++;
                        }
                    }
                }
                line_start = i + 1;
            }
        }
        digest = (digest ^ kv_cnt) * 16777619;
    }

    return digest;
}
