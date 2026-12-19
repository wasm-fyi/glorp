#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "guest_modules.hpp"
#include "vm.hpp"

using namespace glorp_wasm;

namespace {

static inline void fold_stats(uint64_t& h, const Instance& inst) {
    const VmStats& s = inst.stats();
    h = glorp_fnv1a64_u64(h, s.instructions);
    h = glorp_fnv1a64_u64(h, s.calls);
    h = glorp_fnv1a64_u64(h, s.indirect_calls);
    h = glorp_fnv1a64_u64(h, s.branches);
    h = glorp_fnv1a64_u64(h, s.mem_loads);
    h = glorp_fnv1a64_u64(h, s.mem_stores);
    h = glorp_fnv1a64_u64(h, s.mem_grows);
    h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(s.max_operand_depth) << 32) | s.max_call_depth);
    h = glorp_fnv1a64_u64(h, inst.module().section_count);
    h = glorp_fnv1a64_u64(h, inst.memory_pages());
}

static bool run_fibonacci_guest(uint64_t& h) {
    Instance vm;
    if (vm.instantiate(kGuest_fibonacci, kGuest_fibonacci_len) != Status::Ok) return false;

    // 1. Recursive Fibonacci (deep call-frame stack + mutable global counter)
    Val arg1[1] = { Val::from_i32(20) };
    Val out{};
    if (vm.invoke("fib_rec", arg1, 1, &out) != Status::Ok) return false;
    if (out.as_i32() != 6765) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    Val calls{};
    if (vm.invoke("get_calls", nullptr, 0, &calls) != Status::Ok) return false;
    if (calls.as_i32() != 21891) return false;
    h = glorp_fnv1a64_u64(h, calls.as_u64());

    if (vm.invoke("reset_calls", nullptr, 0, nullptr) != Status::Ok) return false;
    arg1[0] = Val::from_i32(18);
    if (vm.invoke("fib_rec", arg1, 1, &out) != Status::Ok) return false;
    if (out.as_i32() != 2584) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    // 2. Iterative 64-bit Fibonacci across 0..92
    for (int32_t n = 0; n <= 92; n++) {
        arg1[0] = Val::from_i32(n);
        if (vm.invoke("fib_iter_u64", arg1, 1, &out) != Status::Ok) return false;
        h = glorp_fnv1a64_u64(h, out.as_u64());
        if (n == 92 && out.as_u64() != 7540113804746346429ULL) return false;
    }

    // 3. Matrix exponentiation F(n) mod m for large 64-bit n
    const uint64_t queries[4][2] = {
        { 1000000ULL,       1000000007ULL },
        { 123456789012ULL,  1000000007ULL },
        { 999999999ULL,     998244353ULL  },
        { 0x123456789ABCULL, 1000000009ULL },
    };
    for (int i = 0; i < 4; i++) {
        Val args2[2] = { Val::from_u64(queries[i][0]), Val::from_u64(queries[i][1]) };
        if (vm.invoke("fib_matrix_mod", args2, 2, &out) != Status::Ok) return false;
        if (i == 0 && out.as_u64() != 918091266ULL) return false;
        h = glorp_fnv1a64_u64(h, out.as_u64());
    }

    // 4. Memoized DP Fibonacci inside guest linear memory
    arg1[0] = Val::from_i32(80);
    if (vm.invoke("fib_memo_checksum", arg1, 1, &out) != Status::Ok) return false;
    if (out.as_u64() != 3785041468419840037ULL) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    // Hash memoized table directly out of guest linear memory
    h = glorp_fnv1a64_bytes(h, vm.memory_data(), 81u * 8u);
    fold_stats(h, vm);
    return true;
}

static bool run_crc32_guest(uint64_t& h) {
    Instance vm;
    // Instantiation runs (start $init_crc_table) and loads active data segments
    if (vm.instantiate(kGuest_crc32, kGuest_crc32_len) != Status::Ok) return false;

    // 1. Standard IEEE 802.3 check values from embedded Data segments
    Val args2[2] = { Val::from_i32(0x2000), Val::from_i32(9) };
    Val out{};
    if (vm.invoke("crc32", args2, 2, &out) != Status::Ok) return false;
    if (out.as_u32() != 0xCBF43926u) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    args2[0] = Val::from_i32(0x2010);
    args2[1] = Val::from_i32(43);
    if (vm.invoke("crc32", args2, 2, &out) != Status::Ok) return false;
    if (out.as_u32() != 0x414FA339u) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    // 2. Combined active-data vector suite
    if (vm.invoke("check_vectors", nullptr, 0, &out) != Status::Ok) return false;
    if (out.as_u64() != 9996753256738155315ULL) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    // 3. Grow guest memory + PRNG/br_table buffer synthesis + CRC32 + Adler32
    args2[0] = Val::from_i32(0x12345678);
    args2[1] = Val::from_i32(4096);
    if (vm.invoke("grow_fill_and_hash", args2, 2, &out) != Status::Ok) return false;
    if (out.as_u64() != 15368880411095068020ULL) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    args2[0] = Val::from_i32(static_cast<int32_t>(0x9E3779B9u));
    args2[1] = Val::from_i32(8192);
    if (vm.invoke("grow_fill_and_hash", args2, 2, &out) != Status::Ok) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    // Verify generated lookup table in guest memory
    h = glorp_fnv1a64_bytes(h, vm.memory_data(), 256u * 4u);
    fold_stats(h, vm);
    return true;
}

static bool run_quicksort_guest(uint64_t& h) {
    Instance vm;
    if (vm.instantiate(kGuest_quicksort, kGuest_quicksort_len) != Status::Ok) return false;

    struct Pass {
        uint32_t base;
        int32_t count;
        int32_t seed;
        int32_t cmp_idx;
        bool adversarial;
    };
    const Pass passes[4] = {
        { 0x0000u, 512, static_cast<int32_t>(0xCAFEBABEu), 0, false }, // signed asc
        { 0x1000u, 512, static_cast<int32_t>(0x13572468u), 1, false }, // signed desc
        { 0x2000u, 384, static_cast<int32_t>(0xDEADBEEFu), 2, false }, // abs asc
        { 0x3000u, 384, 0,                                 3, true  }, // adversarial u32 asc
    };

    for (int p = 0; p < 4; p++) {
        const Pass& ps = passes[p];
        Val out{};
        if (ps.adversarial) {
            Val fargs[2] = { Val::from_u32(ps.base), Val::from_i32(ps.count) };
            if (vm.invoke("fill_adversarial", fargs, 2, &out) != Status::Ok) return false;
        } else {
            Val fargs[3] = { Val::from_u32(ps.base), Val::from_i32(ps.count), Val::from_i32(ps.seed) };
            if (vm.invoke("fill_prng", fargs, 3, &out) != Status::Ok) return false;
        }
        h = glorp_fnv1a64_u64(h, out.as_u64());

        // Sort using call_indirect comparator
        Val qargs[4] = {
            Val::from_u32(ps.base),
            Val::from_i32(0),
            Val::from_i32(ps.count - 1),
            Val::from_i32(ps.cmp_idx),
        };
        if (vm.invoke("quicksort", qargs, 4, nullptr) != Status::Ok) return false;

        // Verify monotonicity and hash sorted slice
        Val vargs[3] = { Val::from_u32(ps.base), Val::from_i32(ps.count), Val::from_i32(ps.cmp_idx) };
        if (vm.invoke("verify_and_hash", vargs, 3, &out) != Status::Ok) return false;
        if (out.as_u64() == 0) return false;
        if (p == 0 && out.as_u64() != 2988612725344850784ULL) return false;
        h = glorp_fnv1a64_u64(h, out.as_u64());

        // Binary search queries on sorted guest array (hits + misses)
        const uint8_t* mem = vm.memory_data();
        for (int q = 0; q < 16; q++) {
            int32_t sample_idx = (q * 29) % ps.count;
            uint32_t addr = ps.base + static_cast<uint32_t>(sample_idx) * 4u;
            int32_t key = static_cast<int32_t>(
                static_cast<uint32_t>(mem[addr])
                | (static_cast<uint32_t>(mem[addr + 1]) << 8)
                | (static_cast<uint32_t>(mem[addr + 2]) << 16)
                | (static_cast<uint32_t>(mem[addr + 3]) << 24)
            );
            if ((q & 3) == 3) key ^= 0x00010001; // perturb some queries to test misses too
            Val bargs[4] = {
                Val::from_u32(ps.base),
                Val::from_i32(ps.count),
                Val::from_i32(key),
                Val::from_i32(ps.cmp_idx),
            };
            if (vm.invoke("binary_search", bargs, 4, &out) != Status::Ok) return false;
            if ((q & 3) != 3 && out.as_i32() < 0) return false; // unperturbed key must be found!
            h = glorp_fnv1a64_u64(h, out.as_u64());
        }
    }

    Val stats{};
    if (vm.invoke("get_stats", nullptr, 0, &stats) != Status::Ok) return false;
    h = glorp_fnv1a64_u64(h, stats.as_u64());
    fold_stats(h, vm);
    return true;
}

static bool run_numeric_guest(uint64_t& h) {
    Instance vm;
    if (vm.instantiate(kGuest_mvp_numeric, kGuest_mvp_numeric_len) != Status::Ok) return false;

    Val arg1[1] = { Val::from_i32(512) };
    Val out{};
    if (vm.invoke("run_mvp_suite", arg1, 1, &out) != Status::Ok) return false;
    if (out.as_u64() != 2958293470628110141ULL) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    arg1[0] = Val::from_i32(768);
    if (vm.invoke("run_mvp_suite", arg1, 1, &out) != Status::Ok) return false;
    h = glorp_fnv1a64_u64(h, out.as_u64());

    fold_stats(h, vm);
    return true;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    if (!run_fibonacci_guest(h)) return 0ULL;
    if (!run_crc32_guest(h)) return 0ULL;
    if (!run_quicksort_guest(h)) return 0ULL;
    if (!run_numeric_guest(h)) return 0ULL;
    return h;
}
