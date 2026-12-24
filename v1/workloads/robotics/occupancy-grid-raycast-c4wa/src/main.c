int iabs(int v) {
    return v < 0 ? -v : v;
}

int clamp_lo(int v) {
    if (v < -120) return -120;
    if (v > 120) return 120;
    return v;
}

int trace_beam(int *grid, int x0, int y0, int x1, int y1) {
    int dx = iabs(x1 - x0);
    int dy = iabs(y1 - y0);
    int sx = x0 < x1 ? 1 : -1;
    int sy = y0 < y1 ? 1 : -1;
    int err = dx - dy;
    int x = x0;
    int y = y0;
    int steps = 0;

    for (; steps < 64; ) {
        int idx = (y << 5) + x;
        if (x == x1 && y == y1) {
            grid[idx] = clamp_lo(grid[idx] + 18);
            break;
        }
        grid[idx] = clamp_lo(grid[idx] - 5);
        int e2 = err << 1;
        if (e2 > -dy) {
            err -= dy;
            x += sx;
        }
        if (e2 < dx) {
            err += dx;
            y += sy;
        }
        if (x < 0 || x >= 32 || y < 0 || y >= 32) break;
        steps++;
    }
    return steps;
}

extern int benchmark() {
    int *grid = (int *)1024;
    int i;
    int beam;
    int seed = 314159265;
    int acc = -2128831035;

    for (i = 0; i < 1024; i++) {
        grid[i] = 0;
    }

    for (beam = 0; beam < 480; beam++) {
        int ox = 16 + ((beam >> 5) & 3) - 2;
        int oy = 16 + ((beam >> 3) & 3) - 2;
        int tx;
        int ty;
        seed = seed * 1664525 + 1013904223;
        tx = (int)((seed >> 16) & 31);
        seed = seed * 1664525 + 1013904223;
        ty = (int)((seed >> 16) & 31);
        trace_beam(grid, ox, oy, tx, ty);
    }

    for (i = 0; i < 1024; i++) {
        acc = (acc ^ (grid[i] + 128)) * 16777619;
    }
    return (int)acc;
}
