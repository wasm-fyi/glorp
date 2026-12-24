int append_num(char *buf, int pos, int v, int *tmp) {
    int n = 0;
    if (v == 0) {
        buf[pos] = (char)48;
        pos++;
        return pos;
    }
    for (; v > 0 && n < 8; ) {
        tmp[n] = v % 10;
        n++;
        v = v / 10;
    }
    for (int i = n - 1; i >= 0; i--) {
        buf[pos] = (char)(48 + tmp[i]);
        pos++;
    }
    return pos;
}

extern int benchmark() {
    char *buf = (char *)1024;
    int *tmp = (int *)4096;
    int seed = 31415926;
    int digest = 216613626;

    for (int round = 0; round < 16; round++) {
        int pos = 0;
        for (int row = 0; row < 40; row++) {
            seed = seed * 1664525 + 1013904223;
            pos = append_num(buf, pos, (seed >> 16) & 1023, tmp);
            buf[pos] = (char)44; pos++;

            buf[pos] = (char)34; pos++;
            buf[pos] = (char)(97 + (row & 15)); pos++;
            buf[pos] = (char)44; pos++;
            buf[pos] = (char)34; pos++;
            buf[pos] = (char)34; pos++;
            buf[pos] = (char)(97 + ((row + round) & 15)); pos++;
            buf[pos] = (char)34; pos++;
            buf[pos] = (char)44; pos++;

            seed = seed * 1664525 + 1013904223;
            pos = append_num(buf, pos, (seed >> 18) & 4095, tmp);
            buf[pos] = (char)10; pos++;
        }

        int in_q = 0;
        int cell_num = 0;
        int is_num = 1;
        int cell_hash = 17;
        int fields = 0;
        int rows = 0;

        for (int i = 0; i < pos; i++) {
            int c = (int)buf[i] & 255;
            if (in_q) {
                if (c == 34) {
                    if (i + 1 < pos && ((int)buf[i + 1] & 255) == 34) {
                        cell_hash = cell_hash * 31 + 34;
                        i++;
                    } else {
                        in_q = 0;
                    }
                } else {
                    cell_hash = cell_hash * 31 + c;
                }
            } else {
                if (c == 34) {
                    in_q = 1;
                    is_num = 0;
                } else if (c == 44 || c == 10) {
                    fields++;
                    digest = (digest ^ (is_num ? cell_num : cell_hash)) * 16777619;
                    cell_num = 0;
                    is_num = 1;
                    cell_hash = 17;
                    if (c == 10) rows++;
                } else if (c >= 48 && c <= 57) {
                    cell_num = cell_num * 10 + (c - 48);
                    cell_hash = cell_hash * 31 + c;
                } else {
                    is_num = 0;
                    cell_hash = cell_hash * 31 + c;
                }
            }
        }
        digest = (digest ^ (rows * 17 + fields)) * 16777619;
    }

    return digest;
}
