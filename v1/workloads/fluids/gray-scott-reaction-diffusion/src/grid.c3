module grid;

const usz NX = 72;
const usz NY = 72;
const usz N_CELLS = NX * NY;

struct GrayScottGrid {
    double[N_CELLS] u0;
    double[N_CELLS] v0;
    double[N_CELLS] u1;
    double[N_CELLS] v1;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn void init_morphogenesis_seeds(GrayScottGrid* g, int regime_idx) {
    for (usz i = 0; i < N_CELLS; i++) {
        g.u0[i] = 1.0;
        g.v0[i] = 0.0;
        g.u1[i] = 1.0;
        g.v1[i] = 0.0;
    }

    ulong rng = 0x4752415953434F54 + (ulong)regime_idx * 0x9e3779b97f4a7c15;
    int num_patches = 5 + regime_idx;
    for (int p = 0; p < num_patches; p++) {
        usz cx = 10 + (usz)(splitmix64(&rng) % (NX - 20));
        usz cy = 10 + (usz)(splitmix64(&rng) % (NY - 20));
        usz rad = 3 + (usz)(p & 1);
        for (usz dy = 0; dy <= rad * 2; dy++) {
            usz y = (cy + dy + NY - rad) % NY;
            for (usz dx = 0; dx <= rad * 2; dx++) {
                usz x = (cx + dx + NX - rad) % NX;
                usz idx = y * NX + x;
                double jit = (double)(splitmix64(&rng) & 0xFF) / 2550.0;
                g.u0[idx] = 0.50 + jit;
                g.v0[idx] = 0.25 + jit * 0.5;
            }
        }
    }
}
