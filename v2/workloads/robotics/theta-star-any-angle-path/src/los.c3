module los;

const int MAX_W = 128;
const int MAX_H = 128;
const int MAX_CELLS = MAX_W * MAX_H;

struct GridMap {
    int width;
    int height;
    char[MAX_CELLS] blocked;
}

fn int abs_i32(int v) @inline {
    return v < 0 ? -v : v;
}

fn double abs_f64(double v) @inline {
    return v < 0.0 ? -v : v;
}

fn long round_i64(double v) @inline {
    if (v >= 0.0) {
        return (long)(v + 0.5);
    }
    return (long)(v - 0.5);
}

fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 14; i++) {
        double next = 0.5 * (g + x / g);
        if (abs_f64(next - g) <= 1e-13 * next) {
            return next;
        }
        g = next;
    }
    return g;
}

fn double dist_cells(int x0, int y0, int x1, int y1) @inline {
    double dx = (double)(x1 - x0);
    double dy = (double)(y1 - y0);
    return sqrt_f64(dx * dx + dy * dy);
}

fn bool is_blocked(GridMap* map, int x, int y) @inline {
    if (x < 0 || y < 0 || x >= map.width || y >= map.height) {
        return true;
    }
    return map.blocked[y * map.width + x] != 0;
}

/**
 * Supercover Bresenham line-of-sight check between cell centers (x0, y0) and (x1, y1).
 * Uses exact integer grid traversal checking corner-grazing cells when the ray passes
 * through or near cell boundaries so any-angle segments never clip obstacle corners.
 */
fn bool line_of_sight(GridMap* map, int x0, int y0, int x1, int y1) {
    if (is_blocked(map, x0, y0) || is_blocked(map, x1, y1)) {
        return false;
    }
    if (x0 == x1 && y0 == y1) {
        return true;
    }

    int dx = x1 - x0;
    int dy = y1 - y0;
    int sx = 1;
    int sy = 1;
    if (dx < 0) {
        dx = -dx;
        sx = -1;
    }
    if (dy < 0) {
        dy = -dy;
        sy = -1;
    }

    int x = x0;
    int y = y0;
    int f = 0;

    if (dx >= dy) {
        while (x != x1) {
            f += dy;
            if (f >= dx) {
                if (is_blocked(map, x + sx, y)) return false;
                if (is_blocked(map, x, y + sy)) return false;
                y += sy;
                f -= dx;
            }
            if (f != 0 && is_blocked(map, x + sx, y + sy)) {
                // Keep supercover safety when ray travels slightly inside next row
                if (f * 2 > dx && is_blocked(map, x, y + sy)) return false;
            }
            x += sx;
            if (is_blocked(map, x, y)) return false;
        }
    } else {
        while (y != y1) {
            f += dx;
            if (f >= dy) {
                if (is_blocked(map, x, y + sy)) return false;
                if (is_blocked(map, x + sx, y)) return false;
                x += sx;
                f -= dy;
            }
            if (f != 0 && is_blocked(map, x + sx, y + sy)) {
                if (f * 2 > dy && is_blocked(map, x + sx, y)) return false;
            }
            y += sy;
            if (is_blocked(map, x, y)) return false;
        }
    }
    return true;
}
