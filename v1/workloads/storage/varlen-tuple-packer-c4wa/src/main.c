int compact_page(char *page, int *slot_off, int *slot_len, int n_slots, char *tmp) {
    int write_end = 4096;
    int i;
    int k;
    for (i = 0; i < n_slots; i++) {
        int len = slot_len[i];
        int off = slot_off[i];
        if (len > 0 && off >= 0) {
            write_end -= len;
            for (k = 0; k < len; k++) {
                tmp[write_end + k] = page[off + k];
            }
            slot_off[i] = write_end;
        }
    }
    for (i = write_end; i < 4096; i++) {
        page[i] = tmp[i];
    }
    return write_end;
}

extern int benchmark() {
    char *page = (char *)1024;
    char *tmp = (char *)6144;
    int *slot_off = (int *)12288;
    int *slot_len = (int *)16384;
    int round;
    int seed = 73829104;
    int acc = -2128831035;

    for (round = 0; round < 24; round++) {
        int free_end = 4096;
        int n_slots = 0;
        int max_slots = 128;
        int op;
        int i;

        for (i = 0; i < max_slots; i++) {
            slot_off[i] = -1;
            slot_len[i] = 0;
        }

        for (op = 0; op < 240; op++) {
            int act;
            seed = seed * 1664525 + 1013904223;
            act = (seed >> 16) & 3;
            if (act == 0 && n_slots > 0) {
                int idx = (seed >> 8) % n_slots;
                if (idx < 0) idx = -idx;
                slot_off[idx] = -1;
                slot_len[idx] = 0;
            } else if (n_slots < max_slots) {
                int tlen;
                int k;
                seed = seed * 1664525 + 1013904223;
                tlen = ((seed >> 16) & 63) + 12;
                int hdr_end = (n_slots + 1) * 8;
                if (free_end - tlen < hdr_end) {
                    free_end = compact_page(page, slot_off, slot_len, n_slots, tmp);
                }
                if (free_end - tlen >= hdr_end) {
                    free_end -= tlen;
                    for (k = 0; k < tlen; k++) {
                        page[free_end + k] = (char)((op + k * 7) & 255);
                    }
                    slot_off[n_slots] = free_end;
                    slot_len[n_slots] = tlen;
                    n_slots++;
                }
            }
        }

        for (i = 0; i < n_slots; i++) {
            if (slot_len[i] > 0) {
                int off = slot_off[i];
                int len = slot_len[i];
                int b0 = page[off] & 255;
                int b1 = page[off + len - 1] & 255;
                acc = (acc ^ (len * 31 + b0 * 7 + b1)) * 16777619;
            }
        }
        acc = (acc ^ free_end) * 16777619;
    }
    return acc;
}
