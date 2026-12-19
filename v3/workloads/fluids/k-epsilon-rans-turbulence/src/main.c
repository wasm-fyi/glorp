#include "rans_types.h"
#include "xxhash.h"

static inline uint32_t quant_f64(double v, double scale) {
    double s = v * scale;
    if (s > 1e9) s = 1e9;
    if (s < -1e9) s = -1e9;
    return (uint32_t)(int32_t)s;
}

static uint64_t run_keps_rans(void) {
    RansDomain d;
    memset(&d, 0, sizeof(d));
    rans_allocate(&d);
    rans_init_diffuser_bend(&d);

    const int outer_iters = 42;
    double last_imb = 0.0;
    for (int it = 0; it < outer_iters; it++) {
        last_imb = rans_simple_step(&d, it);
        rans_keps_step(&d);
    }

    // Aggregate turbulent kinetic energy, pressure drop across bend, and field hash
    double total_k = 0.0;
    double p_in = 0.0;
    double p_out = 0.0;
    int n_in = 0;
    int n_out = 0;
    for (int y = 1; y < RANS_NY - 1; y++) {
        if (!d.solid[ridx(2, y)]) { p_in += d.p[ridx(2, y)]; n_in++; }
        if (!d.solid[ridx(RANS_NX - 3, y)]) { p_out += d.p[ridx(RANS_NX - 3, y)]; n_out++; }
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (!d.solid[id]) total_k += d.k[id];
        }
    }
    double dp = (n_in ? p_in / n_in : 0.0) - (n_out ? p_out / n_out : 0.0);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, d.exn_clamp_events);
    h = glorp_fnv1a64_u64(h, quant_f64(last_imb, 10000.0));
    h = glorp_fnv1a64_u64(h, quant_f64(total_k, 10000.0));
    h = glorp_fnv1a64_u64(h, quant_f64(dp, 10000.0));

    uint32_t* qbuf = (uint32_t*)glorp_malloc(sizeof(uint32_t) * 256);
    int qi = 0;
    for (int i = 0; i < RANS_CELLS; i += 3) {
        if (d.solid[i]) continue;
        qbuf[qi++] = quant_f64(d.u[i], 10000.0);
        qbuf[qi++] = quant_f64(d.v[i], 10000.0);
        qbuf[qi++] = quant_f64(d.k[i], 100000.0);
        qbuf[qi++] = quant_f64(d.eps[i], 100000.0);
        qbuf[qi++] = quant_f64(d.mut[i], 1000000.0);
        if (qi >= 245) {
            h ^= XXH64(qbuf, (size_t)qi * sizeof(uint32_t), 0x9e3779b97f4a7c15ULL);
            h = glorp_fnv1a64_u64(h, (uint64_t)qi);
            qi = 0;
        }
    }
    if (qi > 0) {
        h ^= XXH64(qbuf, (size_t)qi * sizeof(uint32_t), 0x9e3779b97f4a7c15ULL);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_keps_rans();
}
