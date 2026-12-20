#include "pell_solver.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    static constexpr uint64_t kCases[] = {
        61ULL, 109ULL, 157ULL, 277ULL, 421ULL, 541ULL, 661ULL, 991ULL,
        1021ULL, 1621ULL, 2029ULL, 4093ULL, 9973ULL, 10007ULL, 99991ULL, 100003ULL,
    };

    for (uint64_t D : kCases) {
        PellSolution cf = solve_pell_continued_fraction(D);
        if (!verify_pell_equation(D, cf.x, cf.y, 1)) {
            return 0xDEAD0001ULL;
        }

        PellSolution chak = solve_pell_chakravala(D);
        if (!verify_pell_equation(D, chak.x, chak.y, 1)) {
            return 0xDEAD0002ULL;
        }

        // Fundamental minimal solution from Continued Fraction and Chakravala MUST match bit-for-bit!
        if (cf.x.cmp(chak.x) != 0 || cf.y.cmp(chak.y) != 0) {
            return 0xDEAD0003ULL;
        }

        // Compute 2nd and 3rd Pell harmonics via Brahmagupta composition and verify x_n^2 - D y_n^2 = 1
        MpInt D_mp(D);
        MpInt xn = cf.x;
        MpInt yn = cf.y;
        for (int k = 2; k <= 3; ++k) {
            MpInt x_next = cf.x * xn + D_mp * cf.y * yn;
            MpInt y_next = cf.x * yn + cf.y * xn;
            xn = static_cast<MpInt&&>(x_next);
            yn = static_cast<MpInt&&>(y_next);
            if (!verify_pell_equation(D, xn, yn, 1)) {
                return 0xDEAD0004ULL;
            }
        }

        h = glorp_fnv1a64_u64(h, D);
        h = glorp_fnv1a64_u64(h, cf.period);
        h = glorp_fnv1a64_u64(h, chak.period);
        h = cf.x.fnv_hash(h);
        h = cf.y.fnv_hash(h);
        h = xn.fnv_hash(h);
    }

    return h;
}
