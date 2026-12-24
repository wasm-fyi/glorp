int cm_hash(int key, int seed) {
    int h = (key * seed) ^ (seed >> 7);
    h = h * 265443576;
    return (h >> 16) & 255;
}

extern int benchmark() {
    int *tbl = (int *)1024;
    int *seeds = (int *)6144;
    int rows = 4;
    int cols = 256;

    seeds[0] = 1664525;
    seeds[1] = 22695477;
    seeds[2] = 1103515245;
    seeds[3] = 69069;

    for (int i = 0; i < rows * cols; i++) {
        tbl[i] = 0;
    }

    int rng = 88776655;
    for (int i = 0; i < 4000; i++) {
        rng = rng * 1664525 + 1013904223;
        int tier = (rng >> 24) & 7;
        int key = 0;
        if (tier < 4) key = (rng >> 12) & 15;
        else if (tier < 7) key = 16 + ((rng >> 12) & 63);
        else key = 80 + ((rng >> 12) & 255);

        for (int r = 0; r < rows; r++) {
            int c = cm_hash(key, seeds[r]);
            tbl[r * cols + c] = tbl[r * cols + c] + 1;
        }
    }

    int heavy_cnt = 0;
    int digest = 5381;
    for (int k = 0; k < 336; k++) {
        int est = 1000000;
        for (int r = 0; r < rows; r++) {
            int c = cm_hash(k, seeds[r]);
            int v = tbl[r * cols + c];
            if (v < est) est = v;
        }
        if (est >= 50) heavy_cnt++;
        digest = ((digest << 5) + digest) ^ est;
    }

    return digest ^ (heavy_cnt * 131071);
}
