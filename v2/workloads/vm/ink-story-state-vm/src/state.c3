module state;

import bytecode;

const uint MAX_CALLSTACK = 16;
const uint MAX_CHOICES   = 8;
const uint OUT_BUF_CAP   = 2048;
const uint VISIT_MAP_CAP = 64; // power of 2 open-addressing hash map

extern fn void* memcpy(void* dst, void* src, usz n);
extern fn void* memset(void* dst, int c, usz n);

struct CallFrame {
    char knot_id;
    uint pc;
}

struct InkChoice {
    int  choice_id;
    char text_id;
    char target_knot;
    char sticky;
}

struct VisitBucket {
    char occupied;
    char knot_id;
    uint visits;
    uint last_turn;
}

struct InkVmState {
    bytecode::InkStory* story;
    CallFrame[MAX_CALLSTACK] callstack;
    uint csp;
    char cur_knot;
    uint pc;

    int[32] eval_stack;
    uint esp;

    int[bytecode::MAX_VARS] vars;

    InkChoice[MAX_CHOICES] choices;
    uint num_choices;

    // Bitmask of consumed once-only choices (by choice_id)
    ulong once_consumed_mask;

    // Open-addressing visit-count map
    VisitBucket[VISIT_MAP_CAP] visit_map;
    uint turn_index;

    // Glue / whitespace-trimmed output buffer
    char[OUT_BUF_CAP] out_buf;
    uint out_len;
    bool pending_glue;
    bool at_line_start;

    // Telemetry
    uint steps;
    uint choices_taken;
    uint tunnels_entered;
}

fn void vm_reset(InkVmState* vm, bytecode::InkStory* story) {
    vm.story = story;
    vm.csp = 0;
    vm.cur_knot = 0;
    vm.pc = story.knots[0].start_pc;
    vm.esp = 0;
    vm.num_choices = 0;
    vm.once_consumed_mask = 0;
    vm.turn_index = 1;
    vm.out_len = 0;
    vm.pending_glue = false;
    vm.at_line_start = true;
    vm.steps = 0;
    vm.choices_taken = 0;
    vm.tunnels_entered = 0;

    // Bulk-memory zero initialization (emits memory.fill!)
    memset(&vm.vars[0], 0, bytecode::MAX_VARS * 4);
    memset(&vm.visit_map[0], 0, VISIT_MAP_CAP * 12);
    memset(&vm.out_buf[0], 0, OUT_BUF_CAP);
}

fn uint visit_slot(InkVmState* vm, char knot_id) {
    uint h = ((uint)knot_id * 2654435761u) & (VISIT_MAP_CAP - 1);
    for (uint probe = 0; probe < VISIT_MAP_CAP; probe++) {
        uint idx = (h + probe) & (VISIT_MAP_CAP - 1);
        if (vm.visit_map[idx].occupied == 0 || vm.visit_map[idx].knot_id == knot_id) {
            return idx;
        }
    }
    return 0;
}

fn void record_visit(InkVmState* vm, char knot_id) {
    uint idx = visit_slot(vm, knot_id);
    if (vm.visit_map[idx].occupied == 0) {
        vm.visit_map[idx].occupied = 1;
        vm.visit_map[idx].knot_id = knot_id;
        vm.visit_map[idx].visits = 1;
    } else {
        vm.visit_map[idx].visits++;
    }
    vm.visit_map[idx].last_turn = vm.turn_index;
}

fn uint get_visits(InkVmState* vm, char knot_id) {
    uint idx = visit_slot(vm, knot_id);
    if (vm.visit_map[idx].occupied == 0) return 0;
    return vm.visit_map[idx].visits;
}

fn int get_turns_since(InkVmState* vm, char knot_id) {
    uint idx = visit_slot(vm, knot_id);
    if (vm.visit_map[idx].occupied == 0) return -1;
    return (int)(vm.turn_index - vm.visit_map[idx].last_turn);
}

fn usz cstr_len(char* s) {
    usz n = 0;
    while (s[n] != 0) n++;
    return n;
}

// Append text honoring Ink glue (<>) and whitespace/newline trimming
fn void emit_text(InkVmState* vm, char* txt) {
    usz n = cstr_len(txt);
    if (n == 0) return;

    // Trim trailing spaces/newlines if glue <> is active
    if (vm.pending_glue) {
        while (vm.out_len > 0) {
            char prev = vm.out_buf[vm.out_len - 1];
            if (prev == ' ' || prev == '\n') {
                vm.out_len--;
            } else {
                break;
            }
        }
        // Also trim leading spaces from incoming chunk
        usz skip = 0;
        while (skip < n && (txt[skip] == ' ' || txt[skip] == '\n')) skip++;
        txt = (char*)((uptr)txt + skip);
        n -= skip;
        vm.pending_glue = false;
    } else if (vm.at_line_start) {
        while (n > 0 && *txt == ' ') {
            txt = (char*)((uptr)txt + 1);
            n--;
        }
    }

    if (n == 0) return;
    if (vm.out_len + (uint)n >= OUT_BUF_CAP) {
        // Slide output window via bulk-memory memcpy (memory.copy!)
        uint half = vm.out_len / 2;
        memcpy(&vm.out_buf[0], &vm.out_buf[half], vm.out_len - half);
        vm.out_len -= half;
    }
    memcpy(&vm.out_buf[vm.out_len], txt, n);
    vm.out_len += (uint)n;
    vm.at_line_start = (vm.out_buf[vm.out_len - 1] == '\n');
}

fn void emit_newline(InkVmState* vm) {
    if (vm.pending_glue) {
        return; // Glue suppresses newline!
    }
    if (!vm.at_line_start && vm.out_len + 1 < OUT_BUF_CAP) {
        vm.out_buf[vm.out_len++] = '\n';
        vm.at_line_start = true;
    }
}

fn void push(InkVmState* vm, int v) @inline {
    if (vm.esp < 32) vm.eval_stack[vm.esp++] = v;
}

fn int pop(InkVmState* vm) @inline {
    if (vm.esp == 0) return 0;
    return vm.eval_stack[--vm.esp];
}

// Run VM until either WAIT_CHOICE (returns 1) or DONE/END (returns 0)
fn int vm_step_until_yield(InkVmState* vm) {
    bytecode::InkStory* s = vm.story;
    while (vm.steps < 50000) {
        if (vm.pc >= s.code_len) return 0;
        bytecode::InkInstr* ins = &s.code[vm.pc];
        vm.pc++;
        vm.steps++;

        switch (ins.op) {
        case bytecode::OP_END:
        case bytecode::OP_DONE:
            return 0;
        case bytecode::OP_TEXT:
            emit_text(vm, s.strings[(uint)ins.arg_a]);
            break;
        case bytecode::OP_GLUE:
            vm.pending_glue = true;
            break;
        case bytecode::OP_NEWLINE:
            emit_newline(vm);
            break;
        case bytecode::OP_PUSH_INT:
            push(vm, ins.imm);
            break;
        case bytecode::OP_LOAD_VAR:
            push(vm, vm.vars[(uint)ins.arg_a]);
            break;
        case bytecode::OP_STORE_VAR:
            vm.vars[(uint)ins.arg_a] = pop(vm);
            break;
        case bytecode::OP_ADD:
            { int b = pop(vm); int a = pop(vm); push(vm, a + b); }
            break;
        case bytecode::OP_SUB:
            { int b = pop(vm); int a = pop(vm); push(vm, a - b); }
            break;
        case bytecode::OP_EQ:
            { int b = pop(vm); int a = pop(vm); push(vm, a == b ? 1 : 0); }
            break;
        case bytecode::OP_LT:
            { int b = pop(vm); int a = pop(vm); push(vm, a < b ? 1 : 0); }
            break;
        case bytecode::OP_GT:
            { int b = pop(vm); int a = pop(vm); push(vm, a > b ? 1 : 0); }
            break;
        case bytecode::OP_AND:
            { int b = pop(vm); int a = pop(vm); push(vm, (a != 0 && b != 0) ? 1 : 0); }
            break;
        case bytecode::OP_OR:
            { int b = pop(vm); int a = pop(vm); push(vm, (a != 0 || b != 0) ? 1 : 0); }
            break;
        case bytecode::OP_NOT:
            { int a = pop(vm); push(vm, a == 0 ? 1 : 0); }
            break;
        case bytecode::OP_VISIT_COUNT:
            push(vm, (int)get_visits(vm, ins.arg_a));
            break;
        case bytecode::OP_TURNS_SINCE:
            push(vm, get_turns_since(vm, ins.arg_a));
            break;
        case bytecode::OP_JUMP_IF_FALSE:
            if (pop(vm) == 0) vm.pc = (uint)ins.imm;
            break;
        case bytecode::OP_JUMP:
            vm.pc = (uint)ins.imm;
            break;
        case bytecode::OP_DIVERT:
            vm.cur_knot = ins.arg_a;
            vm.pc = s.knots[(uint)ins.arg_a].start_pc;
            record_visit(vm, ins.arg_a);
            break;
        case bytecode::OP_TUNNEL:
            if (vm.csp < MAX_CALLSTACK) {
                vm.callstack[vm.csp++] = { vm.cur_knot, vm.pc };
                vm.cur_knot = ins.arg_a;
                vm.pc = s.knots[(uint)ins.arg_a].start_pc;
                record_visit(vm, ins.arg_a);
                vm.tunnels_entered++;
            }
            break;
        case bytecode::OP_TUNNEL_RET:
            if (vm.csp > 0) {
                vm.csp--;
                vm.cur_knot = vm.callstack[vm.csp].knot_id;
                vm.pc = vm.callstack[vm.csp].pc;
            } else {
                return 0;
            }
            break;
        case bytecode::OP_ADD_CHOICE:
            {
                bool cond_ok = true;
                if ((ins.flags & 2) != 0) {
                    cond_ok = (pop(vm) != 0);
                }
                bool sticky = (ins.flags & 1) != 0;
                ulong bit = 1UL << (uint)(ins.imm & 63);
                bool already_used = (!sticky) && ((vm.once_consumed_mask & bit) != 0);
                if (cond_ok && !already_used && vm.num_choices < MAX_CHOICES) {
                    vm.choices[vm.num_choices++] = { ins.imm, ins.arg_a, ins.arg_b, sticky ? (char)1 : (char)0 };
                }
            }
            break;
        case bytecode::OP_WAIT_CHOICE:
            if (vm.num_choices == 0) return 0;
            return 1;
        default:
            return 0;
        }
    }
    return 0;
}

fn bool vm_choose(InkVmState* vm, uint choice_idx) {
    if (choice_idx >= vm.num_choices) return false;
    InkChoice ch = vm.choices[choice_idx];
    if (ch.sticky == 0) {
        vm.once_consumed_mask |= (1UL << (uint)(ch.choice_id & 63));
    }
    emit_text(vm, vm.story.strings[(uint)ch.text_id]);
    emit_newline(vm);
    vm.num_choices = 0;
    vm.turn_index++;
    vm.choices_taken++;
    vm.cur_knot = ch.target_knot;
    vm.pc = vm.story.knots[(uint)ch.target_knot].start_pc;
    record_visit(vm, ch.target_knot);
    return true;
}
