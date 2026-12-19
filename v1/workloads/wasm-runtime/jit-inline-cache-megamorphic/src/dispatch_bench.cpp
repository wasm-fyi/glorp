#include "dispatch_bench.hpp"
#include "classes.hpp"
#include "glorp_shim.h"

namespace ic {

static constexpr uint32_t POOL_SIZE = 1024;

static bool verify_64_vtables(const VTable *const *vtables) {
    // Verify all 64 vtables have distinct type_ids and distinct eval addresses
    PolyObject probe{};
    probe.hdr.id = 7;
    probe.hdr.state = 0x12345678u;
    probe.hdr.acc = 0xCAFEBABE00001111ULL;
    probe.aux0 = 0x5555AAAA11112222ULL;
    probe.aux1 = 0x9999333377774444ULL;
    probe.coeff = 42;
    probe.mask = 0xFF00FF00u;

    uint64_t prev_vals[NUM_CLASSES];
    for (uint32_t i = 0; i < NUM_CLASSES; ++i) {
        if (!vtables[i] || vtables[i]->type_id != i) return false;
        probe.hdr.vptr = vtables[i];
        uint64_t v = probe.hdr.vptr->eval(&probe.hdr, 0x123456789ABCDEF0ULL);
        prev_vals[i] = v;
        for (uint32_t j = 0; j < i; ++j) {
            if (vtables[i]->eval == vtables[j]->eval) return false;
            if (prev_vals[i] == prev_vals[j]) return false;
        }
    }
    return true;
}

__attribute__((noinline))
static uint64_t dispatch_batch(ObjHeader **objs, uint32_t count, uint32_t stride, uint64_t seed) {
    uint64_t h = seed;
    uint32_t idx = 0;
    for (uint32_t step = 0; step < count; ++step) {
        ObjHeader *obj = objs[idx];
        ObjHeader *peer = objs[(idx + 7u) & (count - 1u)];
        const VTable *vt = obj->vptr;

        // 4 consecutive indirect method dispatches per object (stress IC + BTB)
        uint64_t e = vt->eval(obj, h);
        vt->transform(obj, static_cast<uint32_t>(e));
        uint32_t w = vt->weight(obj);
        uint64_t c = vt->combine(obj, peer);

        h = glorp_fnv1a64_u64(h, e ^ c ^ static_cast<uint64_t>(w));
        idx = (idx + stride) & (count - 1u);
    }
    return h;
}

uint64_t run_megamorphic_workload() {
    const VTable *vtables[NUM_CLASSES];
    init_classes_lo(vtables);
    init_classes_hi(vtables);

    if (!verify_64_vtables(vtables)) {
        return 0xDEAD0001ULL;
    }

    PolyObject *storage = static_cast<PolyObject *>(glorp_malloc(POOL_SIZE * sizeof(PolyObject)));
    ObjHeader **mono_ptrs = static_cast<ObjHeader **>(glorp_malloc(POOL_SIZE * sizeof(ObjHeader *)));
    ObjHeader **poly4_ptrs = static_cast<ObjHeader **>(glorp_malloc(POOL_SIZE * sizeof(ObjHeader *)));
    ObjHeader **mega_ptrs = static_cast<ObjHeader **>(glorp_malloc(POOL_SIZE * sizeof(ObjHeader *)));
    if (!storage || !mono_ptrs || !poly4_ptrs || !mega_ptrs) {
        return 0xDEAD0002ULL;
    }

    uint64_t rng = 0x4D4547415F494336ULL;
    for (uint32_t i = 0; i < POOL_SIZE; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        // Assign receiver classes rotating across all 64 types with prime permutation
        uint32_t cls = ((i * 29u) ^ static_cast<uint32_t>(r >> 32)) & (NUM_CLASSES - 1u);
        storage[i].hdr.vptr = vtables[cls];
        storage[i].hdr.id = i;
        storage[i].hdr.state = static_cast<uint32_t>(r);
        storage[i].hdr.acc = r ^ (static_cast<uint64_t>(i) * 0x9E3779B97F4A7C15ULL);
        storage[i].aux0 = glorp_splitmix64(&rng);
        storage[i].aux1 = glorp_splitmix64(&rng);
        storage[i].coeff = static_cast<uint32_t>(r >> 16) | 1u;
        storage[i].mask = static_cast<uint32_t>(r >> 40);

        mega_ptrs[i] = &storage[i].hdr;
        mono_ptrs[i] = &storage[i & ~63u].hdr; // monomorphic target (class 0 / same vptr block)
        poly4_ptrs[i] = &storage[(i & 3u) * 16u].hdr;
    }

    // Ensure mono_ptrs truly targets a single receiver class
    for (uint32_t i = 0; i < POOL_SIZE; ++i) {
        mono_ptrs[i] = &storage[0].hdr;
    }

    uint64_t h = glorp_fnv1a64_init();

    // 1. Monomorphic inline-cache warmup phase
    h = dispatch_batch(mono_ptrs, POOL_SIZE, 1u, h);

    // 2. 4-way polymorphic inline-cache phase
    h = dispatch_batch(poly4_ptrs, POOL_SIZE, 5u, h);

    // 3. 64-way megamorphic dispatch across multiple odd strides (forces BTB/IC miss storm)
    static constexpr uint32_t STRIDES[6] = { 1u, 13u, 37u, 101u, 251u, 509u };
    for (uint32_t pass = 0; pass < 6; ++pass) {
        h = dispatch_batch(mega_ptrs, POOL_SIZE, STRIDES[pass], h);
    }

    // Fold final object states
    for (uint32_t i = 0; i < POOL_SIZE; i += 8) {
        h = glorp_fnv1a64_u64(h, storage[i].hdr.acc ^ storage[i].hdr.state);
    }
    return h;
}

} // namespace ic
