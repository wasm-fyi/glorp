#include "treap.hpp"
#include "glorp_shim.h"

static bool verify_kat() {
    treap::ImplicitTreap tr;
    tr.init(512, 0x9988776655443322ULL);

    int64_t ref[256];
    int32_t ref_n = 0;

    uint64_t rng = 0x1122334455667788ULL;
    for (int i = 0; i < 64; i++) {
        int64_t v = static_cast<int64_t>(glorp_splitmix64(&rng) % 1000ULL) - 500;
        tr.insert_at(i, v);
        ref[ref_n++] = v;
    }

    for (int step = 0; step < 250; step++) {
        uint64_t op = glorp_splitmix64(&rng) % 6ULL;
        if (op == 0 && ref_n < 200) {
            int32_t pos = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n + 1));
            int64_t val = static_cast<int64_t>(glorp_splitmix64(&rng) % 2000ULL) - 1000;
            tr.insert_at(pos, val);
            for (int32_t j = ref_n; j > pos; j--) ref[j] = ref[j - 1];
            ref[pos] = val;
            ref_n++;
        } else if (op == 1 && ref_n > 10) {
            int32_t a = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n));
            int32_t b = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            if (a == b) b++;
            tr.erase_range(a, b);
            int32_t d = b - a;
            for (int32_t j = a; j + d < ref_n; j++) ref[j] = ref[j + d];
            ref_n -= d;
        } else if (op == 2 && ref_n >= 2) {
            int32_t a = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n));
            int32_t b = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            tr.range_reverse(a, b);
            for (int32_t i = a, j = b - 1; i < j; i++, j--) {
                int64_t tmp = ref[i]; ref[i] = ref[j]; ref[j] = tmp;
            }
        } else if (op == 3 && ref_n >= 1) {
            int32_t a = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n));
            int32_t b = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            int64_t delta = static_cast<int64_t>(glorp_splitmix64(&rng) % 200ULL) - 100;
            tr.range_add(a, b, delta);
            for (int32_t i = a; i < b; i++) ref[i] += delta;
        } else if (op == 4 && ref_n >= 2) {
            int32_t a = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n));
            int32_t b = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            if (a < b) {
                int32_t sh = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(b - a));
                tr.cyclic_shift(a, b, sh);
                int64_t tmp[256];
                int32_t len = b - a;
                for (int32_t i = 0; i < len; i++) {
                    tmp[(i + sh) % len] = ref[a + i];
                }
                for (int32_t i = 0; i < len; i++) ref[a + i] = tmp[i];
            }
        } else if (ref_n >= 1) {
            int32_t a = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n));
            int32_t b = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ref_n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            if (a == b) b++;
            int64_t sum = 0;
            int64_t mn = ref[a];
            for (int32_t i = a; i < b; i++) {
                sum += ref[i];
                if (ref[i] < mn) mn = ref[i];
            }
            if (tr.range_sum(a, b) != sum) { tr.destroy(); return false; }
            if (tr.range_min(a, b) != mn) { tr.destroy(); return false; }
        }
    }

    if (tr.size() != ref_n) { tr.destroy(); return false; }
    for (int32_t i = 0; i < ref_n; i++) {
        if (tr.get_at(i) != ref[i]) { tr.destroy(); return false; }
    }
    tr.destroy();
    return true;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_kat()) return 0xDEAD0001ULL;

    treap::ImplicitTreap tr;
    tr.init(8192, 0x20261218CAFEBABEULL);

    uint64_t rng = 0x777788889999AAAAULL;
    for (int32_t i = 0; i < 2048; i++) {
        int64_t v = static_cast<int64_t>(glorp_splitmix64(&rng) % 10000ULL) - 5000;
        tr.insert_at(i, v);
    }

    uint64_t acc = glorp_fnv1a64_init();
    for (int step = 0; step < 3000; step++) {
        int32_t n = tr.size();
        uint64_t r = glorp_splitmix64(&rng);
        int32_t op = static_cast<int32_t>(r % 7ULL);

        if (op == 0 && n < 6000) {
            int32_t pos = static_cast<int32_t>((r >> 8) % static_cast<uint64_t>(n + 1));
            int64_t val = static_cast<int64_t>(glorp_splitmix64(&rng) % 20000ULL) - 10000;
            tr.insert_at(pos, val);
        } else if (op == 1 && n > 1024) {
            int32_t pos = static_cast<int32_t>((r >> 8) % static_cast<uint64_t>(n - 4));
            tr.erase_range(pos, pos + 4);
        } else if (n >= 2) {
            int32_t a = static_cast<int32_t>((r >> 8) % static_cast<uint64_t>(n));
            int32_t b = static_cast<int32_t>((r >> 24) % static_cast<uint64_t>(n)) + 1;
            if (a > b) { int32_t t = a; a = b; b = t; }
            if (a == b) b++;

            if (op == 2) {
                tr.range_reverse(a, b);
            } else if (op == 3) {
                int64_t delta = static_cast<int64_t>((r >> 40) % 200ULL) - 100;
                tr.range_add(a, b, delta);
            } else if (op == 4) {
                int32_t sh = static_cast<int32_t>((r >> 40) % static_cast<uint64_t>(b - a));
                tr.cyclic_shift(a, b, sh);
            } else if (op == 5) {
                acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(tr.range_sum(a, b)));
            } else {
                acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(tr.range_min(a, b)));
            }
        }
    }

    acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(tr.size()));
    acc = glorp_fnv1a64_u64(acc, tr.hash_inorder());
    tr.destroy();
    return acc;
}
