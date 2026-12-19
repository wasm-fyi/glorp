#ifndef SHADOW_STACK_H
#define SHADOW_STACK_H

#include <stdint.h>

#define MAX_FRAMES       64u
#define MAX_JMPS         32u
#define MAX_CLEANUPS     512u
#define MAX_HANDLES      256u
#define SHADOW_MEM_BYTES 32768u
#define INVALID_IDX      0xFFFFFFFFu

typedef enum {
    CLEANUP_RELEASE_HANDLE = 1,
    CLEANUP_RESTORE_REG    = 2,
    CLEANUP_UNLOCK_SLOT    = 3
} CleanupKind;

typedef struct {
    uint32_t kind;
    uint32_t target;
    uint32_t saved_val;
    uint32_t seq_id;
    uint32_t prev_cleanup;
} CleanupNode;

typedef struct {
    uint32_t func_id;
    uint32_t return_pc;
    uint32_t saved_sp;
    uint32_t local_off;
    uint32_t local_words;
    uint32_t cleanup_head;
    uint32_t accum;
} ShadowFrame;

typedef struct {
    uint32_t frame_depth;
    uint32_t saved_sp;
    uint32_t resume_pc;
    uint32_t tag_mask;
    uint32_t caught_tag;
    uint32_t caught_payload;
} JmpBuf;

typedef struct {
    uint8_t *shadow_mem;
    ShadowFrame *frames;
    JmpBuf *jmps;
    CleanupNode *cleanups;
    uint8_t *handles;
    uint32_t *locks;
    uint32_t *reg_bank;

    uint32_t frame_depth;
    uint32_t jmp_depth;
    uint32_t shadow_sp;
    uint32_t cleanup_top;
    uint32_t next_seq;
    int32_t  open_handles;

    uint64_t cleanup_trace_hash;
    uint32_t total_frames_pushed;
    uint32_t total_unwound_frames;
    uint32_t total_cleanups_run;
    uint32_t total_longjmps;
} ShadowRuntime;

void ss_init(ShadowRuntime *rt);
uint32_t ss_push_frame(ShadowRuntime *rt, uint32_t func_id, uint32_t ret_pc, uint32_t local_words);
void ss_pop_frame_normal(ShadowRuntime *rt);
uint32_t ss_push_cleanup(ShadowRuntime *rt, uint32_t kind, uint32_t target, uint32_t saved_val);
uint32_t ss_alloc_handle(ShadowRuntime *rt, uint32_t slot);
uint32_t ss_setjmp(ShadowRuntime *rt, uint32_t resume_pc, uint32_t tag_mask);
void ss_pop_jmp(ShadowRuntime *rt);
uint32_t ss_longjmp(ShadowRuntime *rt, uint32_t tag, uint32_t payload, uint32_t *out_resume_pc);

void ss_write_local(ShadowRuntime *rt, uint32_t idx, uint32_t val);
uint32_t ss_read_local(const ShadowRuntime *rt, uint32_t idx);

#endif
