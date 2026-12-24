int lsr32(int x, int r) {
    return (int)(((unsigned int)x) >> ((unsigned int)r));
}

void build_crc32c_table(int *tab) {
    int poly = -2097792136;
    int c;
    int i;
    int j;
    for (i = 0; i < 256; i = i + 1) {
        c = i;
        for (j = 0; j < 8; j = j + 1) {
            if ((c & 1) != 0) {
                c = lsr32(c, 1) ^ poly;
            } else {
                c = lsr32(c, 1);
            }
        }
        tab[i] = c;
    }
}

extern int benchmark() {
    int *tab = (int *)1024;
    char *buf = (char *)4096;
    int rng = 1281701377;
    int crc;
    int checksum = 811234567;
    int chunk;
    int i;
    int idx;

    build_crc32c_table(tab);

    for (chunk = 0; chunk < 16; chunk = chunk + 1) {
        for (i = 0; i < 256; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            buf[i] = (char)((rng >> 24) & 255);
        }
        crc = -1;
        for (i = 0; i < 256; i = i + 1) {
            idx = (crc ^ ((int)buf[i] & 255)) & 255;
            crc = lsr32(crc, 8) ^ tab[idx];
        }
        crc = crc ^ (-1);
        checksum = (checksum * 16777619) ^ crc;
    }
    return checksum;
}
