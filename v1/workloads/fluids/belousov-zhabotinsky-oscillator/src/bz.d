module bz;

@nogc nothrow:

enum size_t GRID_W = 80;
enum size_t GRID_H = 80;
enum size_t GRID_N = GRID_W * GRID_H;

struct BZGrid {
    double[GRID_N] a0 = 0.0;
    double[GRID_N] b0 = 0.0;
    double[GRID_N] c0 = 0.0;
    double[GRID_N] a1 = 0.0;
    double[GRID_N] b1 = 0.0;
    double[GRID_N] c1 = 0.0;
    ubyte[GRID_N] obstacle = 0;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private double clamp01(double v) {
    if (v < 0.0) return 0.0;
    if (v > 1.0) return 1.0;
    return v;
}

void bz_init(BZGrid* g) {
    ulong rng = 0x425A5F4F53433236UL;

    for (size_t y = 0; y < GRID_H; y++) {
        for (size_t x = 0; x < GRID_W; x++) {
            size_t idx = y * GRID_W + x;
            // Inert chemical barrier to shear wavefronts into self-healing spiral waves
            if (x >= 34 && x <= 44 && y >= 22 && y <= 52) {
                g.obstacle[idx] = 1;
                g.a0[idx] = 0.0;
                g.b0[idx] = 0.0;
                g.c0[idx] = 0.0;
            } else {
                g.obstacle[idx] = 0;
                double r0 = cast(double)(splitmix64(&rng) & 0xFFFF) / 65536.0;
                double r1 = cast(double)(splitmix64(&rng) & 0xFFFF) / 65536.0;
                double r2 = cast(double)(splitmix64(&rng) & 0xFFFF) / 65536.0;
                // Normalize onto three-species simplex
                double sum = r0 + r1 + r2 + 1e-6;
                g.a0[idx] = r0 / sum;
                g.b0[idx] = r1 / sum;
                g.c0[idx] = r2 / sum;
            }
        }
    }

    // Seed two asymmetric target-wave pacemakers
    for (size_t y = 16; y <= 24; y++) {
        for (size_t x = 16; x <= 24; x++) {
            size_t idx = y * GRID_W + x;
            if (!g.obstacle[idx]) {
                g.a0[idx] = 0.85;
                g.b0[idx] = 0.10;
                g.c0[idx] = 0.05;
            }
        }
    }
    for (size_t y = 52; y <= 60; y++) {
        for (size_t x = 52; x <= 60; x++) {
            size_t idx = y * GRID_W + x;
            if (!g.obstacle[idx]) {
                g.a0[idx] = 0.05;
                g.b0[idx] = 0.85;
                g.c0[idx] = 0.10;
            }
        }
    }
}

void bz_step(BZGrid* g, bool ping) {
    const double alpha = 1.2;
    const double beta = 1.0;
    const double gamma = 1.0;
    const double inv9 = 1.0 / 9.0;

    double* sa = ping ? &g.a0[0] : &g.a1[0];
    double* sb = ping ? &g.b0[0] : &g.b1[0];
    double* sc = ping ? &g.c0[0] : &g.c1[0];

    double* da = ping ? &g.a1[0] : &g.a0[0];
    double* db = ping ? &g.b1[0] : &g.b0[0];
    double* dc = ping ? &g.c1[0] : &g.c0[0];

    for (size_t y = 0; y < GRID_H; y++) {
        size_t ym = (y == 0) ? (GRID_H - 1) : (y - 1);
        size_t yp = (y + 1 == GRID_H) ? 0 : (y + 1);
        size_t rm = ym * GRID_W;
        size_t r0 = y * GRID_W;
        size_t rp = yp * GRID_W;

        for (size_t x = 0; x < GRID_W; x++) {
            size_t idx = r0 + x;
            if (g.obstacle[idx]) {
                da[idx] = 0.0;
                db[idx] = 0.0;
                dc[idx] = 0.0;
                continue;
            }

            size_t xm = (x == 0) ? (GRID_W - 1) : (x - 1);
            size_t xp = (x + 1 == GRID_W) ? 0 : (x + 1);

            double avg_a = (sa[rm + xm] + sa[rm + x] + sa[rm + xp] +
                            sa[r0 + xm] + sa[idx]    + sa[r0 + xp] +
                            sa[rp + xm] + sa[rp + x] + sa[rp + xp]) * inv9;
            double avg_b = (sb[rm + xm] + sb[rm + x] + sb[rm + xp] +
                            sb[r0 + xm] + sb[idx]    + sb[r0 + xp] +
                            sb[rp + xm] + sb[rp + x] + sb[rp + xp]) * inv9;
            double avg_c = (sc[rm + xm] + sc[rm + x] + sc[rm + xp] +
                            sc[r0 + xm] + sc[idx]    + sc[r0 + xp] +
                            sc[rp + xm] + sc[rp + x] + sc[rp + xp]) * inv9;

            da[idx] = clamp01(avg_a + avg_a * (alpha * avg_b - gamma * avg_c));
            db[idx] = clamp01(avg_b + avg_b * (beta  * avg_c - alpha * avg_a));
            dc[idx] = clamp01(avg_c + avg_c * (gamma * avg_a - beta  * avg_b));
        }
    }
}
