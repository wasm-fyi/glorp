#include "scumm_vm.h"

static ScummInsn g_code[MAX_CODE];
static uint16_t g_code_len = 0;
static ScriptDef g_scripts[MAX_SCRIPTS];
static ScriptSlot g_slots[MAX_SLOTS];

static int32_t g_stack[256];
static int32_t g_sp = 0;
static uint8_t g_cutscene_depth = 0;
static uint32_t g_cutscene_saved_mask = 0;

static uint32_t g_ops = 0;
static uint32_t g_switches = 0;
static uint32_t g_cutscenes = 0;

typedef struct {
    int32_t slot_idx;
    int32_t steps_left;
    uint8_t yielded;
} ExecCtx;

typedef void (*OpFn)(ExecCtx *ctx);
static void dispatch_next(ExecCtx *ctx);

static void op_stop(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].status = SS_DEAD;
    ctx->yielded = 1;
}

static void op_push(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    g_stack[g_sp++] = ins.arg0;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_get_var(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    g_stack[g_sp++] = room_var_get(ins.arg0);
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_set_var(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    room_var_set(ins.arg0, g_stack[--g_sp]);
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_add(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    int32_t b = g_stack[--g_sp];
    g_stack[g_sp - 1] += b;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_sub(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    int32_t b = g_stack[--g_sp];
    g_stack[g_sp - 1] -= b;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_mul(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    int32_t b = g_stack[--g_sp];
    g_stack[g_sp - 1] *= b;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_eq(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    int32_t b = g_stack[--g_sp];
    g_stack[g_sp - 1] = (g_stack[g_sp - 1] == b) ? 1 : 0;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_lt(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    int32_t b = g_stack[--g_sp];
    g_stack[g_sp - 1] = (g_stack[g_sp - 1] < b) ? 1 : 0;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_jmp(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc];
    g_slots[ctx->slot_idx].pc = (uint16_t)ins.arg0;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_jnz(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    int32_t v = g_stack[--g_sp];
    if (v != 0) {
        g_slots[ctx->slot_idx].pc = (uint16_t)ins.arg0;
    }
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_start_script(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    int32_t arg = g_stack[--g_sp];
    scumm_start_script((uint8_t)ins.arg0, (uint8_t)ins.arg1, &arg, 1);
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_stop_script(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    for (int i = 0; i < MAX_SLOTS; i++) {
        if (g_slots[i].status != SS_DEAD && g_slots[i].script_id == (uint8_t)ins.arg0) {
            g_slots[i].status = SS_DEAD;
        }
    }
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_freeze(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    for (int i = 0; i < MAX_SLOTS; i++) {
        if (i != ctx->slot_idx && g_slots[i].status != SS_DEAD &&
            g_slots[i].priority < (uint8_t)ins.arg0) {
            g_slots[i].freeze_count++;
        }
    }
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_unfreeze(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    for (int i = 0; i < MAX_SLOTS; i++) {
        if (g_slots[i].freeze_count > 0) {
            g_slots[i].freeze_count--;
        }
    }
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_cutscene(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    g_cutscene_depth++;
    g_cutscenes++;
    g_cutscene_saved_mask = 0;
    for (int i = 0; i < MAX_SLOTS; i++) {
        if (i != ctx->slot_idx && g_slots[i].status != SS_DEAD && g_slots[i].priority < 10) {
            g_slots[i].freeze_count++;
            g_cutscene_saved_mask |= (1u << i);
        }
    }
    g_slots[ctx->slot_idx].cutscene_override = 1;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_end_cutscene(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    if (g_cutscene_depth > 0) g_cutscene_depth--;
    for (int i = 0; i < MAX_SLOTS; i++) {
        if ((g_cutscene_saved_mask & (1u << i)) && g_slots[i].freeze_count > 0) {
            g_slots[i].freeze_count--;
        }
    }
    g_cutscene_saved_mask = 0;
    g_slots[ctx->slot_idx].cutscene_override = 0;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_walk_actor(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    int32_t ty = g_stack[--g_sp];
    int32_t tx = g_stack[--g_sp];
    int32_t pos = room_actor_move(ins.arg0, tx, ty);
    g_stack[g_sp++] = pos;
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_set_obj_state(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    int32_t st = g_stack[--g_sp];
    room_obj_set(ins.arg0, st);
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_get_obj_state(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    g_stack[g_sp++] = room_obj_get(ins.arg0);
    __attribute__((musttail)) return dispatch_next(ctx);
}

static void op_delay(ExecCtx *ctx) {
    ScummInsn ins = g_code[g_slots[ctx->slot_idx].pc++];
    g_slots[ctx->slot_idx].delay_ticks = (uint16_t)ins.arg0;
    g_slots[ctx->slot_idx].status = SS_PAUSED;
    ctx->yielded = 1;
}

static void op_break_here(ExecCtx *ctx) {
    g_slots[ctx->slot_idx].pc++;
    ctx->yielded = 1;
}

static const OpFn g_op_table[SO_OP_COUNT] = {
    op_stop,
    op_push,
    op_get_var,
    op_set_var,
    op_add,
    op_sub,
    op_mul,
    op_eq,
    op_lt,
    op_jmp,
    op_jnz,
    op_start_script,
    op_stop_script,
    op_freeze,
    op_unfreeze,
    op_cutscene,
    op_end_cutscene,
    op_walk_actor,
    op_set_obj_state,
    op_get_obj_state,
    op_delay,
    op_break_here
};

static void dispatch_next(ExecCtx *ctx) {
    ScriptSlot *s = &g_slots[ctx->slot_idx];
    if (ctx->yielded || s->status != SS_RUNNING || ctx->steps_left <= 0 ||
        s->pc >= g_scripts[s->script_id].end_pc) {
        return;
    }
    ctx->steps_left--;
    g_ops++;
    uint8_t op = g_code[s->pc].op;
    if (op >= SO_OP_COUNT) op = SO_STOP_OBJECT_CODE;
    __attribute__((musttail)) return g_op_table[op](ctx);
}

static uint16_t emit(uint8_t op, int32_t a0, int32_t a1) {
    uint16_t idx = g_code_len++;
    g_code[idx].op = op;
    g_code[idx].arg0 = a0;
    g_code[idx].arg1 = a1;
    return idx;
}

static void build_adventure_scripts(void) {
    /* Script 0 (Room Boot & Puzzle Coordinator, priority 5) */
    g_scripts[0].start_pc = g_code_len;
    g_scripts[0].default_prio = 5;
    emit(SO_PUSH_WORD, 1, 0);
    emit(SO_SET_OBJ_STATE, 10, 0);   /* door 10 closed=1 */
    emit(SO_PUSH_WORD, 0, 0);
    emit(SO_SET_VAR, 1, 0);          /* var[1] = puzzle counter */
    emit(SO_PUSH_WORD, 40, 0);
    emit(SO_START_SCRIPT, 1, 3);     /* start background actor-walk script 1 */
    emit(SO_PUSH_WORD, 7, 0);
    emit(SO_START_SCRIPT, 2, 4);     /* start ambient clock script 2 */
    uint16_t s0_loop = g_code_len;
    emit(SO_GET_VAR, 1, 0);
    emit(SO_PUSH_WORD, 1, 0);
    emit(SO_ADD, 0, 0);
    emit(SO_SET_VAR, 1, 0);
    emit(SO_GET_VAR, 1, 0);
    emit(SO_PUSH_WORD, 15, 0);
    emit(SO_EQ, 0, 0);
    uint16_t jnz_cut = emit(SO_JNZ, 0, 0);
    emit(SO_BREAK_HERE, 0, 0);
    emit(SO_GET_VAR, 1, 0);
    emit(SO_PUSH_WORD, 30, 0);
    emit(SO_LT, 0, 0);
    emit(SO_JNZ, s0_loop, 0);
    emit(SO_STOP_OBJECT_CODE, 0, 0);
    g_code[jnz_cut].arg0 = g_code_len;
    emit(SO_PUSH_WORD, 99, 0);
    emit(SO_START_SCRIPT, 3, 12);    /* launch high-priority cutscene script 3 */
    emit(SO_JMP, s0_loop, 0);
    g_scripts[0].end_pc = g_code_len;

    /* Script 1 (Actor Guybrush Walk Loop, priority 3) */
    g_scripts[1].start_pc = g_code_len;
    g_scripts[1].default_prio = 3;
    uint16_t s1_loop = g_code_len;
    emit(SO_PUSH_WORD, 64, 0);
    emit(SO_PUSH_WORD, 24, 0);
    emit(SO_WALK_ACTOR, 1, 0);
    emit(SO_SET_VAR, 2, 0);
    emit(SO_GET_OBJ_STATE, 10, 0);
    emit(SO_PUSH_WORD, 1, 0);
    emit(SO_ADD, 0, 0);
    emit(SO_SET_OBJ_STATE, 10, 0);
    emit(SO_DELAY, 2, 0);
    emit(SO_GET_VAR, 1, 0);
    emit(SO_PUSH_WORD, 30, 0);
    emit(SO_LT, 0, 0);
    emit(SO_JNZ, s1_loop, 0);
    emit(SO_STOP_OBJECT_CODE, 0, 0);
    g_scripts[1].end_pc = g_code_len;

    /* Script 2 (Ambient Room Timer, priority 4) */
    g_scripts[2].start_pc = g_code_len;
    g_scripts[2].default_prio = 4;
    uint16_t s2_loop = g_code_len;
    emit(SO_GET_VAR, 3, 0);
    emit(SO_PUSH_WORD, 7, 0);
    emit(SO_ADD, 0, 0);
    emit(SO_SET_VAR, 3, 0);
    emit(SO_BREAK_HERE, 0, 0);
    emit(SO_GET_VAR, 3, 0);
    emit(SO_PUSH_WORD, 420, 0);
    emit(SO_LT, 0, 0);
    emit(SO_JNZ, s2_loop, 0);
    emit(SO_STOP_OBJECT_CODE, 0, 0);
    g_scripts[2].end_pc = g_code_len;

    /* Script 3 (Cutscene Override, priority 12: freezes lower-priority scripts!) */
    g_scripts[3].start_pc = g_code_len;
    g_scripts[3].default_prio = 12;
    emit(SO_CUTSCENE, 0, 0);
    emit(SO_PUSH_WORD, 120, 0);
    emit(SO_PUSH_WORD, 40, 0);
    emit(SO_WALK_ACTOR, 2, 0);
    emit(SO_SET_VAR, 4, 0);
    emit(SO_DELAY, 5, 0);
    emit(SO_PUSH_WORD, 2, 0);
    emit(SO_SET_OBJ_STATE, 10, 0);   /* unlock door 10 during cutscene */
    emit(SO_END_CUTSCENE, 0, 0);
    emit(SO_STOP_OBJECT_CODE, 0, 0);
    g_scripts[3].end_pc = g_code_len;
}

void scumm_init(void) {
    room_mem_reset();
    g_code_len = 0;
    g_sp = 0;
    g_cutscene_depth = 0;
    g_cutscene_saved_mask = 0;
    g_ops = 0;
    g_switches = 0;
    g_cutscenes = 0;
    for (int i = 0; i < MAX_SLOTS; i++) {
        g_slots[i].status = SS_DEAD;
        g_slots[i].freeze_count = 0;
        g_slots[i].delay_ticks = 0;
    }
    build_adventure_scripts();
}

void scumm_start_script(uint8_t script_id, uint8_t priority, const int32_t *args, int32_t argc) {
    if (script_id >= MAX_SCRIPTS) return;
    for (int i = 0; i < MAX_SLOTS; i++) {
        if (g_slots[i].status == SS_DEAD) {
            g_slots[i].status = SS_RUNNING;
            g_slots[i].script_id = script_id;
            g_slots[i].priority = priority;
            g_slots[i].freeze_count = 0;
            g_slots[i].cutscene_override = 0;
            g_slots[i].pc = g_scripts[script_id].start_pc;
            g_slots[i].delay_ticks = 0;
            for (int a = 0; a < 4; a++) {
                g_slots[i].locals[a] = (a < argc && args) ? args[a] : 0;
            }
            return;
        }
    }
}

void scumm_run_ticks(int32_t n_ticks) {
    for (int32_t tick = 0; tick < n_ticks; tick++) {
        for (int i = 0; i < MAX_SLOTS; i++) {
            ScriptSlot *s = &g_slots[i];
            if (s->status == SS_DEAD || s->freeze_count > 0) continue;
            if (s->status == SS_PAUSED) {
                if (s->delay_ticks > 0) s->delay_ticks--;
                if (s->delay_ticks == 0) s->status = SS_RUNNING;
                else continue;
            }
            if (s->status == SS_RUNNING) {
                ExecCtx ctx = { i, 128, 0 };
                g_switches++;
                dispatch_next(&ctx);
            }
        }
    }
}

uint32_t scumm_get_ops(void) { return g_ops; }
uint32_t scumm_get_switches(void) { return g_switches; }
uint32_t scumm_get_cutscenes(void) { return g_cutscenes; }
