#include "actor_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Actor behavior layout in isolated memory 1:
 *   state_mem1_off + 0: accumulator state
 *   state_mem1_off + 4: current behavior id
 *   state_mem1_off + 8: message counter
 *   state_mem1_off + 12: last tag
 *   mailbox_mem1_off: [head(4), tail(4), ring[MAILBOX_CAP * 8]]
 */

static uint32_t align16_u32(uint32_t v) {
    return (v + 15u) & ~15u;
}

static void emit_inst(ActorCompilerCtx *ctx, uint8_t op, uint8_t mem_idx,
                      uint16_t target, uint32_t off, uint32_t imm) {
    if (ctx->code_len >= 256u) return;
    LoweredWasm3Inst *ins = &ctx->code[ctx->code_len++];
    ins->wasm_op = op;
    ins->mem_index = mem_idx;
    ins->target_idx = target;
    ins->mem_offset = off;
    ins->imm = imm;
}

static uint32_t assign_actor_slot(ActorCompilerCtx *ctx, uint32_t init_behavior, uint32_t init_state) {
    uint32_t id = ctx->actor_count++;
    ActorMemLayout *lay = &ctx->layouts[id];
    lay->actor_id = id;
    lay->behavior_id = init_behavior;
    ctx->mem1_bump = align16_u32(ctx->mem1_bump);
    lay->state_mem1_off = ctx->mem1_bump;
    ctx->mem1_bump += 16u;
    lay->mailbox_cap = MAILBOX_CAP;
    lay->mailbox_mask = MAILBOX_CAP - 1u;
    lay->mailbox_mem1_off = ctx->mem1_bump;
    ctx->mem1_bump += align16_u32(8u + MAILBOX_CAP * 8u);

    mm_write_u32(lay->state_mem1_off + 0u, init_state);
    mm_write_u32(lay->state_mem1_off + 4u, init_behavior);
    mm_write_u32(lay->state_mem1_off + 8u, 0u);
    mm_write_u32(lay->state_mem1_off + 12u, 0u);

    /* Lower actor state initialization into memory-1 store ops */
    emit_inst(ctx, 0x36u, 1u, (uint16_t)id, lay->state_mem1_off, init_state);
    emit_inst(ctx, 0x36u, 1u, (uint16_t)id, lay->state_mem1_off + 4u, init_behavior);
    return id;
}

static void build_actor_program(ActorCompilerCtx *ctx) {
    ctx->behavior_count = 4u;

    /* Behavior 0: Router - transforms payload, sends to worker, becomes Accumulator */
    ctx->behaviors[0] = (ActorBehavior){
        .behavior_id = 0u,
        .op_count = 4u,
        .ops = {
            { ACT_OP_ADD_STATE, 17u, 0u, 0u },
            { ACT_OP_FWD_NEXT, 1u, 0u, 0u },
            { ACT_OP_BECOME, 1u, 5u, 0u },
            { ACT_OP_DONE, 0u, 0u, 0u }
        }
    };

    /* Behavior 1: Accumulator - multiplies state, spawns/notifies aggregator, becomes Filter */
    ctx->behaviors[1] = (ActorBehavior){
        .behavior_id = 1u,
        .op_count = 4u,
        .ops = {
            { ACT_OP_MUL_STATE, 13u, 0u, 0u },
            { ACT_OP_SEND, 0u, 3u, 7u },
            { ACT_OP_BECOME, 2u, 11u, 0u },
            { ACT_OP_DONE, 0u, 0u, 0u }
        }
    };

    /* Behavior 2: Filter - conditional forwarding and become Reducer */
    ctx->behaviors[2] = (ActorBehavior){
        .behavior_id = 2u,
        .op_count = 4u,
        .ops = {
            { ACT_OP_ADD_STATE, 31u, 0u, 0u },
            { ACT_OP_FWD_NEXT, 2u, 0u, 0u },
            { ACT_OP_BECOME, 3u, 19u, 0u },
            { ACT_OP_DONE, 0u, 0u, 0u }
        }
    };

    /* Behavior 3: Reducer - folds state back to supervisor and cycles to Router */
    ctx->behaviors[3] = (ActorBehavior){
        .behavior_id = 3u,
        .op_count = 4u,
        .ops = {
            { ACT_OP_MUL_STATE, 7u, 0u, 0u },
            { ACT_OP_SEND, 7u, 2u, 23u },
            { ACT_OP_BECOME, 0u, 3u, 0u },
            { ACT_OP_DONE, 0u, 0u, 0u }
        }
    };
}

static void lower_behaviors_to_wasm3(ActorCompilerCtx *ctx) {
    for (uint32_t a = 0; a < ctx->actor_count; a++) {
        const ActorMemLayout *lay = &ctx->layouts[a];
        for (uint32_t b = 0; b < ctx->behavior_count; b++) {
            const ActorBehavior *beh = &ctx->behaviors[b];
            for (uint32_t k = 0; k < beh->op_count; k++) {
                const ActorOp *op = &beh->ops[k];
                switch (op->kind) {
                    case ACT_OP_ADD_STATE:
                    case ACT_OP_MUL_STATE:
                        emit_inst(ctx, 0x28u, 1u, (uint16_t)a, lay->state_mem1_off, 0u);
                        emit_inst(ctx, 0x36u, 1u, (uint16_t)a, lay->state_mem1_off, op->arg0);
                        break;
                    case ACT_OP_SEND:
                    case ACT_OP_FWD_NEXT: {
                        uint32_t dst = (op->kind == ACT_OP_FWD_NEXT)
                            ? ((a + op->arg0) % ctx->actor_count)
                            : (op->arg0 % ctx->actor_count);
                        emit_inst(ctx, 0x36u, 1u, (uint16_t)dst,
                                  ctx->layouts[dst].mailbox_mem1_off + 8u, op->arg1);
                        break;
                    }
                    case ACT_OP_BECOME:
                        /* return_call_indirect / return_call behavior switch */
                        emit_inst(ctx, 0x13u, 1u, (uint16_t)op->arg0, lay->state_mem1_off + 4u, op->arg1);
                        break;
                    default:
                        break;
                }
            }
        }
    }
}

typedef uint32_t (*BehaviorFn)(ActorCompilerCtx *ctx, uint32_t actor_id,
                               uint32_t tag, uint32_t payload, uint32_t depth);

static uint32_t beh_router(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth);
static uint32_t beh_accum(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth);
static uint32_t beh_filter(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth);
static uint32_t beh_reducer(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth);

static const BehaviorFn kBehaviorTable[4] = {
    beh_router,
    beh_accum,
    beh_filter,
    beh_reducer
};

__attribute__((noinline))
static uint32_t dispatch_tail(ActorCompilerCtx *ctx, uint32_t actor_id,
                              uint32_t tag, uint32_t payload, uint32_t depth) {
    ctx->tail_switches++;
    if (depth == 0u) {
        return mm_read_u32(ctx->layouts[actor_id].state_mem1_off);
    }
    uint32_t next_beh = mm_read_u32(ctx->layouts[actor_id].state_mem1_off + 4u);
    __attribute__((musttail))
    return kBehaviorTable[next_beh & 3u](ctx, actor_id, tag, payload, depth - 1u);
}

static uint32_t beh_router(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth) {
    ActorMemLayout *lay = &ctx->layouts[actor_id];
    uint32_t st = mm_read_u32(lay->state_mem1_off);
    st = (st + payload + tag * 17u) ^ 0x9e3779b9u;
    mm_write_u32(lay->state_mem1_off, st);
    mm_write_u32(lay->state_mem1_off + 4u, 1u);
    mm_write_u32(lay->state_mem1_off + 8u, mm_read_u32(lay->state_mem1_off + 8u) + 1u);

    uint32_t dst = (actor_id + 1u) % ctx->actor_count;
    if ((tag & 1u) == 0u && depth > 0u) {
        if (mm_mailbox_push(ctx->layouts[dst].mailbox_mem1_off, ctx->layouts[dst].mailbox_mask,
                            tag + 1u, st ^ payload)) {
            ctx->total_messages++;
        }
    }
    __attribute__((musttail))
    return dispatch_tail(ctx, actor_id, tag ^ 3u, st + 5u, depth);
}

static uint32_t beh_accum(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth) {
    ActorMemLayout *lay = &ctx->layouts[actor_id];
    uint32_t st = mm_read_u32(lay->state_mem1_off);
    st = st * 13u + payload + tag;
    mm_write_u32(lay->state_mem1_off, st);
    mm_write_u32(lay->state_mem1_off + 4u, 2u);
    mm_write_u32(lay->state_mem1_off + 12u, tag);

    uint32_t dst = (actor_id + 3u) % ctx->actor_count;
    if (depth > 1u && (st & 3u) == 0u) {
        if (mm_mailbox_push(ctx->layouts[dst].mailbox_mem1_off, ctx->layouts[dst].mailbox_mask,
                            tag + 2u, st >> 1)) {
            ctx->total_messages++;
        }
    }
    __attribute__((musttail))
    return dispatch_tail(ctx, actor_id, tag + 1u, st ^ 11u, depth);
}

static uint32_t beh_filter(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth) {
    ActorMemLayout *lay = &ctx->layouts[actor_id];
    uint32_t st = mm_read_u32(lay->state_mem1_off);
    st = (st ^ (payload * 31u)) + 19u;
    mm_write_u32(lay->state_mem1_off, st);
    mm_write_u32(lay->state_mem1_off + 4u, 3u);

    uint32_t dst = (actor_id + 2u) % ctx->actor_count;
    if (depth > 0u && (tag & 3u) == 1u) {
        if (mm_mailbox_push(ctx->layouts[dst].mailbox_mem1_off, ctx->layouts[dst].mailbox_mask,
                            tag ^ 5u, st + 7u)) {
            ctx->total_messages++;
        }
    }
    __attribute__((musttail))
    return dispatch_tail(ctx, actor_id, tag + 3u, st ^ 19u, depth);
}

static uint32_t beh_reducer(ActorCompilerCtx *ctx, uint32_t actor_id, uint32_t tag, uint32_t payload, uint32_t depth) {
    ActorMemLayout *lay = &ctx->layouts[actor_id];
    uint32_t st = mm_read_u32(lay->state_mem1_off);
    st = (st * 7u) ^ (payload + tag + depth + 23u);
    mm_write_u32(lay->state_mem1_off, st);
    mm_write_u32(lay->state_mem1_off + 4u, 0u);
    lay->behavior_id = 0u;
    return st;
}

uint32_t actor_compile_and_run(void) {
    mm_reset(8192u);

    ActorCompilerCtx *ctx = (ActorCompilerCtx *)glorp_calloc(1u, sizeof(ActorCompilerCtx));
    ctx->mem1_bump = 64u;
    build_actor_program(ctx);

    for (uint32_t i = 0; i < 8u; i++) {
        assign_actor_slot(ctx, i & 3u, 0x1000u + i * 131u);
    }
    lower_behaviors_to_wasm3(ctx);

    /* Seed initial mailbox messages across actors */
    for (uint32_t i = 0; i < ctx->actor_count; i++) {
        mm_mailbox_push(ctx->layouts[i].mailbox_mem1_off, ctx->layouts[i].mailbox_mask,
                        i + 1u, (i + 1u) * 97u);
        ctx->total_messages++;
    }

    /* Scheduler drains actor mailboxes using tail-called behavior switches */
    uint32_t acc = 0u;
    for (uint32_t round = 0; round < 24u; round++) {
        uint32_t progressed = 0u;
        for (uint32_t a = 0; a < ctx->actor_count; a++) {
            uint64_t msg = mm_mailbox_pop(ctx->layouts[a].mailbox_mem1_off, ctx->layouts[a].mailbox_mask);
            if (msg != 0ull) {
                uint32_t tag = (uint32_t)((msg >> 32) & 0x7fffffffu);
                uint32_t payload = (uint32_t)(msg & 0xffffffffu);
                uint32_t cur_beh = mm_read_u32(ctx->layouts[a].state_mem1_off + 4u) & 3u;
                acc ^= kBehaviorTable[cur_beh](ctx, a, tag, payload, 3u);
                progressed = 1u;
            }
        }
        if (!progressed) break;
    }

    uint32_t mem1_hash = mm_hash_region(64u, (ctx->mem1_bump - 64u) >> 2);
    uint32_t code_hash = XXH32(ctx->code, ctx->code_len * sizeof(LoweredWasm3Inst), 0x41435452u);
    uint32_t layout_hash = XXH32(ctx->layouts, ctx->actor_count * sizeof(ActorMemLayout), code_hash);
    return acc ^ mem1_hash ^ layout_hash ^ (ctx->total_messages * 2654435761u) ^ ctx->tail_switches;
}
