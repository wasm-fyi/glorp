int kern_pair(int a, int b) {
    int h = ((a * 31 + b * 17) & 15);
    if (h == 0 || h == 5) { return -3; }
    if (h == 2 || h == 9) { return -2; }
    if (h == 13) { return 1; }
    return 0;
}

extern int benchmark() {
    int *adv = (int *)1024;
    int *asc = (int *)1536;
    int *desc = (int *)2048;
    int *run = (int *)4096;
    int i;

    for (i = 0; i < 64; i = i + 1) {
        adv[i] = 8 + ((i * 7 + 3) & 15);
        asc[i] = 12 + (i & 7);
        desc[i] = 2 + (i & 3);
    }
    adv[0] = 10;

    int n = 512;
    int seed = 90909;
    for (i = 0; i < n; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int g = (seed >> 16) & 63;
        if ((i % 7) == 6) { g = 0; }
        run[i] = g;
    }

    int max_w = 420;
    int pen_x = 0;
    int base_y = 0;
    int line_asc = 0;
    int line_desc = 0;
    int lines = 1;
    int prev = -1;
    int acc = 0;

    for (i = 0; i < n; i = i + 1) {
        int g = run[i];
        int k = 0;
        if (prev >= 0 && g != 0 && prev != 0) {
            k = kern_pair(prev, g);
        }
        int step = adv[g] + k;
        if (pen_x + step > max_w) {
            base_y = base_y + line_asc + line_desc + 4;
            lines = lines + 1;
            pen_x = 0;
            line_asc = 0;
            line_desc = 0;
            prev = -1;
            step = adv[g];
        }
        if (asc[g] > line_asc) { line_asc = asc[g]; }
        if (desc[g] > line_desc) { line_desc = desc[g]; }
        acc = (acc * 31 + pen_x + base_y + g) & 2147483647;
        pen_x = pen_x + step;
        prev = g;
    }

    return acc ^ (lines * 1009) ^ (base_y * 17) ^ pen_x;
}
