#include "shadow_stack.h"
#include "glorp_shim.h"

void ss_init(ShadowRuntime *rt) {
    rt->shadow_mem = (uint8_t *)glorp_malloc(SHADOW_MEM_BYTES);
    rt->frames     = (ShadowFrame *)glorp_malloc(sizeof(ShadowFrame) * MAX_FRAMES);
    rt->jmps       = (JmpBuf *)glorp_malloc(sizeof(JmpBuf) * MAX_JMPS);
    rt->cleanups   = (CleanupNode *)glorp_malloc(sizeof(CleanupNode) * MAX_CLEANUPS);
    rt->handles    = (uint8_t *)glorp_malloc(MAX_HANDLES);
    rt->locks      = (uint32_t *)glorp_malloc(sizeof(uint32_t) * 32u);
    rt->reg_bank   = (uint32_t *)glorp_malloc(sizeof(uint32_t) * 16u);

    for (uint32_t i = 0; i < MAX_HANDLES; i++) rt->handles[i] = 0;
    for (uint32_t i = 0; i < 32u; i++) rt->locks[i] = 0;
    for (uint32_t i = 0; i < 16u; i++) rt->reg_bank[i] = 0xA000u + i;

    rt->frame_depth = 0;
    rt->jmp_depth = 0;
    rt->shadow_sp = 0;
    rt->cleanup_top = 0;
    rt->next_seq = 1;
    rt->open_handles = 0;

    rt->cleanup_trace_hash = 14695981039346656037ULL;
    rt->total_frames_pushed = 0;
    rt->total_unwound_frames = 0;
    rt->total_cleanups_run = 0;
    rt->total_longjmps = 0;
}

static void run_cleanup_node(ShadowRuntime *rt, const CleanupNode *c) {
    if (c->kind == CLEANUP_RELEASE_HANDLE) {
        if (c->target < MAX_HANDLES && rt->handles[c->target] != 0) {
            rt->handles[c->target] = 0;
            rt->open_handles--;
        }
    } else if (c->kind == CLEANUP_RESTORE_REG) {
        if (c->target < 16u) {
            rt->reg_bank[c->target] = c->saved_val;
        }
    } else if (c->kind == CLEANUP_UNLOCK_SLOT) {
        if (c->target < 32u && rt->locks[c->target] > 0) {
            rt->locks[c->target]--;
        }
    }
    uint64_t ev = ((uint64_t)c->seq_id << 32) ^ ((uint64_t)c->kind << 24) ^ ((uint64_t)c->target << 8) ^ (uint64_t)rt->frame_depth;
    rt->cleanup_trace_hash ^= ev;
    rt->cleanup_trace_hash *= 1099511628211ULL;
    rt->total_cleanups_run++;
}

static void drain_frame_cleanups(ShadowRuntime *rt, ShadowFrame *f) {
    uint32_t cur = f->cleanup_head;
    while (cur != INVALID_IDX) {
        CleanupNode node = rt->cleanups[cur];
        run_cleanup_node(rt, &node);
        cur = node.prev_cleanup;
    }
    f->cleanup_head = INVALID_IDX;
}

uint32_t ss_push_frame(ShadowRuntime *rt, uint32_t func_id, uint32_t ret_pc, uint32_t local_words) {
    if (rt->frame_depth >= MAX_FRAMES) return 0;
    uint32_t bytes = local_words * 4u;
    if (rt->shadow_sp + bytes > SHADOW_MEM_BYTES) return 0;

    ShadowFrame *f = &rt->frames[rt->frame_depth];
    f->func_id = func_id;
    f->return_pc = ret_pc;
    f->saved_sp = rt->shadow_sp;
    f->local_off = rt->shadow_sp;
    f->local_words = local_words;
    f->cleanup_head = INVALID_IDX;
    f->accum = 0;

    uint32_t *locals = (uint32_t *)(rt->shadow_mem + f->local_off);
    for (uint32_t i = 0; i < local_words; i++) {
        locals[i] = (func_id << 16) ^ (rt->frame_depth << 8) ^ i;
    }

    rt->shadow_sp += bytes;
    rt->frame_depth++;
    rt->total_frames_pushed++;
    return 1;
}

void ss_pop_frame_normal(ShadowRuntime *rt) {
    if (rt->frame_depth == 0) return;
    ShadowFrame *f = &rt->frames[rt->frame_depth - 1u];
    drain_frame_cleanups(rt, f);
    rt->shadow_sp = f->saved_sp;
    rt->frame_depth--;
}

uint32_t ss_push_cleanup(ShadowRuntime *rt, uint32_t kind, uint32_t target, uint32_t saved_val) {
    if (rt->frame_depth == 0 || rt->cleanup_top >= MAX_CLEANUPS) return 0;
    ShadowFrame *f = &rt->frames[rt->frame_depth - 1u];
    uint32_t idx = rt->cleanup_top++;
    rt->cleanups[idx].kind = kind;
    rt->cleanups[idx].target = target;
    rt->cleanups[idx].saved_val = saved_val;
    rt->cleanups[idx].seq_id = rt->next_seq++;
    rt->cleanups[idx].prev_cleanup = f->cleanup_head;
    f->cleanup_head = idx;
    return 1;
}

uint32_t ss_alloc_handle(ShadowRuntime *rt, uint32_t slot) {
    if (slot >= MAX_HANDLES || rt->handles[slot] != 0) return 0;
    rt->handles[slot] = 1;
    rt->open_handles++;
    return ss_push_cleanup(rt, CLEANUP_RELEASE_HANDLE, slot, 0);
}

uint32_t ss_setjmp(ShadowRuntime *rt, uint32_t resume_pc, uint32_t tag_mask) {
    if (rt->jmp_depth >= MAX_JMPS) return 0;
    JmpBuf *jb = &rt->jmps[rt->jmp_depth++];
    jb->frame_depth = rt->frame_depth;
    jb->saved_sp = rt->shadow_sp;
    jb->resume_pc = resume_pc;
    jb->tag_mask = tag_mask;
    jb->caught_tag = 0;
    jb->caught_payload = 0;
    return 1;
}

void ss_pop_jmp(ShadowRuntime *rt) {
    if (rt->jmp_depth > 0) rt->jmp_depth--;
}

uint32_t ss_longjmp(ShadowRuntime *rt, uint32_t tag, uint32_t payload, uint32_t *out_resume_pc) {
    // Search JmpBuf stack top-down for a handler whose tag_mask matches tag
    uint32_t target_jmp = INVALID_IDX;
    for (uint32_t i = rt->jmp_depth; i > 0; i--) {
        if ((rt->jmps[i - 1u].tag_mask & tag) != 0) {
            target_jmp = i - 1u;
            break;
        }
    }
    if (target_jmp == INVALID_IDX) return 0;

    JmpBuf target = rt->jmps[target_jmp];
    // Unwind all frames down to target.frame_depth, running RAII cleanups in strict LIFO order
    while (rt->frame_depth > target.frame_depth) {
        ShadowFrame *f = &rt->frames[rt->frame_depth - 1u];
        drain_frame_cleanups(rt, f);
        rt->shadow_sp = f->saved_sp;
        rt->frame_depth--;
        rt->total_unwound_frames++;
    }

    // Also verify shadow_sp restored to exact checkpoint
    if (rt->shadow_sp != target.saved_sp) return 0;

    rt->jmps[target_jmp].caught_tag = tag;
    rt->jmps[target_jmp].caught_payload = payload;
    rt->jmp_depth = target_jmp + 1u;
    rt->total_longjmps++;
    *out_resume_pc = target.resume_pc;
    return 1;
}

void ss_write_local(ShadowRuntime *rt, uint32_t idx, uint32_t val) {
    if (rt->frame_depth == 0) return;
    ShadowFrame *f = &rt->frames[rt->frame_depth - 1u];
    if (idx >= f->local_words) return;
    uint32_t *locals = (uint32_t *)(rt->shadow_mem + f->local_off);
    locals[idx] = val;
}

uint32_t ss_read_local(const ShadowRuntime *rt, uint32_t idx) {
    if (rt->frame_depth == 0) return 0;
    const ShadowFrame *f = &rt->frames[rt->frame_depth - 1u];
    if (idx >= f->local_words) return 0;
    const uint32_t *locals = (const uint32_t *)(rt->shadow_mem + f->local_off);
    return locals[idx];
}
