#include "vm.h"

// State-machine recursive call simulator exercising 32..44 nested frames and multi-level setjmp/longjmp.
static uint32_t execute_nested_machine(ShadowRuntime *rt, uint32_t max_depth, uint32_t throw_at_depth, uint32_t throw_tag, uint32_t seed) {
    uint32_t sp_before = rt->shadow_sp;
    uint32_t depth_before = rt->frame_depth;

    if (!ss_push_frame(rt, 100u, 0u, 6u)) return 0xDEAD0001u;

    uint32_t state = 0; // 0 = descend, 1 = catch/recover
    uint32_t accum = seed;
    uint32_t target_depth = max_depth;

    if (!ss_setjmp(rt, 1u, 0x0Fu)) return 0xDEAD0002u;

    for (uint32_t step = 0; step < 256u; step++) {
        if (state == 0) {
            if (rt->frame_depth < depth_before + target_depth) {
                uint32_t d = rt->frame_depth - depth_before;
                uint32_t local_words = 4u + (d & 7u);
                if (!ss_push_frame(rt, 200u + d, step + 1u, local_words)) return 0xDEAD0003u;

                // Spill state into explicit linear-memory shadow stack
                ss_write_local(rt, 0u, accum ^ (d * 0x9E3779B9u));
                ss_write_local(rt, 1u, rt->shadow_sp);

                // Register RAII handle, register-save, and lock cleanups on this frame
                uint32_t hslot = (d * 5u + (seed & 31u)) % MAX_HANDLES;
                if (rt->handles[hslot] == 0) {
                    ss_alloc_handle(rt, hslot);
                }
                uint32_t reg_idx = d & 15u;
                ss_push_cleanup(rt, CLEANUP_RESTORE_REG, reg_idx, rt->reg_bank[reg_idx]);
                rt->reg_bank[reg_idx] ^= (d + 1u) * 0x45D9F3Bu;

                uint32_t lock_idx = d & 31u;
                rt->locks[lock_idx]++;
                ss_push_cleanup(rt, CLEANUP_UNLOCK_SLOT, lock_idx, 0u);

                // Every 8 frames install an inner setjmp checkpoint with a selective mask (only bits 1..2)
                if ((d & 7u) == 4u && rt->jmp_depth < MAX_JMPS) {
                    ss_setjmp(rt, 2u, 0x06u);
                }

                accum = (accum * 1664525u + 1013904223u) ^ ss_read_local(rt, 0u);

                if (d == throw_at_depth) {
                    uint32_t resume_pc = 0;
                    if (!ss_longjmp(rt, throw_tag, accum ^ d, &resume_pc)) {
                        return 0xDEAD0004u;
                    }
                    state = resume_pc;
                    if (state == 2u) {
                        // Inner catch handler: verify local invariant then rethrow with outer-only tag 0x08!
                        JmpBuf inner = rt->jmps[rt->jmp_depth - 1u];
                        accum ^= inner.caught_payload;
                        ss_pop_jmp(rt);
                        uint32_t outer_pc = 0;
                        if (!ss_longjmp(rt, 0x08u, accum ^ 0xCAFEu, &outer_pc)) {
                            return 0xDEAD0005u;
                        }
                        state = outer_pc;
                    }
                }
            } else {
                // Reached bottom normally without throwing: unwind normally
                while (rt->frame_depth > depth_before + 1u) {
                    accum ^= ss_read_local(rt, 0u);
                    ss_pop_frame_normal(rt);
                }
                break;
            }
        } else {
            // Outer catch state (resume_pc == 1)
            JmpBuf outer = rt->jmps[rt->jmp_depth - 1u];
            accum ^= outer.caught_payload ^ (outer.caught_tag << 16);
            break;
        }
    }

    ss_pop_jmp(rt);
    ss_pop_frame_normal(rt);

    if (rt->frame_depth != depth_before || rt->shadow_sp != sp_before) return 0xDEAD0006u;
    if (rt->open_handles != 0) return 0xDEAD0007u;
    for (uint32_t i = 0; i < 32u; i++) {
        if (rt->locks[i] != 0) return 0xDEAD0008u;
    }
    for (uint32_t i = 0; i < 16u; i++) {
        if (rt->reg_bank[i] != 0xA000u + i) return 0xDEAD0009u;
    }
    return accum;
}

uint32_t verify_unwind_kats(ShadowRuntime *rt) {
    ss_init(rt);

    // KAT 1: 36-frame descent with longjmp at depth 32 catching inner (tag 0x02) then rethrowing to outer (tag 0x08)
    uint32_t r1 = execute_nested_machine(rt, 36u, 32u, 0x02u, 0x12345678u);
    if ((r1 & 0xFFFF0000u) == 0xDEAD0000u) return r1;
    if (rt->total_unwound_frames < 32u) return 0xDEAD0010u;

    // KAT 2: 40-frame descent with direct outer unwind (tag 0x08 skips all inner 0x06 catches!)
    uint32_t prev_unwound = rt->total_unwound_frames;
    uint32_t r2 = execute_nested_machine(rt, 40u, 35u, 0x08u, 0x87654321u);
    if ((r2 & 0xFFFF0000u) == 0xDEAD0000u) return r2;
    if (rt->total_unwound_frames - prev_unwound != 35u) return 0xDEAD0011u;

    // KAT 3: 34-frame normal return (no throw)
    uint32_t prev_jmps = rt->total_longjmps;
    uint32_t r3 = execute_nested_machine(rt, 34u, 99u, 0x01u, 0xCAFEBABEu);
    if ((r3 & 0xFFFF0000u) == 0xDEAD0000u) return r3;
    if (rt->total_longjmps != prev_jmps) return 0xDEAD0012u;

    return 0;
}

uint64_t run_deep_unwind_workload(ShadowRuntime *rt) {
    ss_init(rt);
    uint64_t h = 14695981039346656037ULL;

    for (uint32_t trial = 0; trial < 48u; trial++) {
        // Reset cleanup pool between trials while keeping cumulative trace hash and counters
        rt->cleanup_top = 0;
        uint32_t max_depth = 32u + (trial % 13u); // 32..44 frames deep
        uint32_t throw_depth = (trial % 5u == 0) ? 99u : (24u + (trial % (max_depth - 24u)));
        uint32_t tag = (trial & 1u) ? 0x02u : 0x08u;

        uint32_t res = execute_nested_machine(rt, max_depth, throw_depth, tag, 0x517CC1B7u ^ (trial * 0x9E3779B9u));
        if ((res & 0xFFFF0000u) == 0xDEAD0000u) return (uint64_t)res;

        h ^= (uint64_t)res;
        h *= 1099511628211ULL;
    }

    h ^= rt->cleanup_trace_hash;
    h *= 1099511628211ULL;
    h ^= ((uint64_t)rt->total_frames_pushed << 32) | (uint64_t)rt->total_unwound_frames;
    h *= 1099511628211ULL;
    h ^= ((uint64_t)rt->total_cleanups_run << 32) | (uint64_t)rt->total_longjmps;
    h *= 1099511628211ULL;
    return h;
}
