int sin_approx(int deg) {
    int a = deg % 360;
    int sign = 1;
    if (a < 0) a += 360;
    if (a >= 180) {
        a -= 180;
        sign = -1;
    }
    int num = 4 * a * (180 - a) * 256;
    int den = 40500 - a * (180 - a);
    return sign * (num / den);
}

int cos_approx(int deg) {
    return sin_approx(deg + 90);
}

extern int benchmark() {
    int *wx = (int *)1024;
    int *wy = (int *)2048;
    int nw = 64;
    int i;
    int step;
    int rx = 0;
    int ry = 0;
    int heading = 0;
    int wp_idx = 0;
    int acc = -2128831035;

    for (i = 0; i < nw; i++) {
        int ang = i * 18;
        int rad = 1200 + ((i & 7) * 90);
        wx[i] = (rad * cos_approx(ang)) >> 8;
        wy[i] = (rad * sin_approx(ang)) >> 8;
    }

    for (step = 0; step < 600; step++) {
        int ld2 = 220 * 220;
        int best = wp_idx;
        int k;
        int gx;
        int gy;
        int dx;
        int dy;
        int ch;
        int sh;
        int local_y;
        int dist2;
        int curv;

        for (k = 0; k < 12; k++) {
            int idx = (wp_idx + k) % nw;
            int tx = wx[idx] - rx;
            int ty = wy[idx] - ry;
            int d2 = tx * tx + ty * ty;
            best = idx;
            if (d2 >= ld2) break;
        }
        wp_idx = best;
        gx = wx[best];
        gy = wy[best];
        dx = gx - rx;
        dy = gy - ry;
        ch = cos_approx(heading);
        sh = sin_approx(heading);
        local_y = (-sh * dx + ch * dy) >> 8;
        dist2 = dx * dx + dy * dy;
        if (dist2 < 64) dist2 = 64;
        curv = (2 * local_y * 1024) / dist2;
        if (curv > 35) curv = 35;
        if (curv < -35) curv = -35;

        heading = (heading + curv) % 360;
        if (heading < 0) heading += 360;
        rx += (48 * cos_approx(heading)) >> 8;
        ry += (48 * sin_approx(heading)) >> 8;

        acc = (acc ^ (rx * 31 + ry * 17 + curv)) * 16777619;
    }
    return (int)acc;
}
