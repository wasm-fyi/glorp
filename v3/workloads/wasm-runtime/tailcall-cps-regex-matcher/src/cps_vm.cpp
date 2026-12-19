#include "cps_regex.hpp"
#include "glorp_shim.h"

namespace {

static constexpr uint32_t RES_FAIL = 0;
static constexpr uint32_t RES_MATCH = 1;
static constexpr uint32_t RES_ABORT = 2;

static constexpr uint32_t MAX_VM_FRAMES = 65536;

inline uint32_t push_frame(
    CpsVm *vm,
    FrameKind kind,
    uint8_t aux8,
    uint16_t aux16,
    uint32_t a,
    uint32_t b,
    uint32_t c,
    uint32_t next
) {
    if (vm->frame_top >= vm->max_frames) {
        return NO_ID;
    }
    uint32_t id = vm->frame_top++;
    Frame &f = vm->frames[id];
    f.kind = kind;
    f.aux8 = aux8;
    f.aux16 = aux16;
    f.a = a;
    f.b = b;
    f.c = c;
    f.next = next;
    return id;
}

uint32_t eval_node(CpsVm *vm, uint32_t node_id, uint32_t rep_count, uint32_t pos, uint32_t cont_id, uint32_t fail_id);
uint32_t apply_cont(CpsVm *vm, uint32_t cont_id, uint32_t unused, uint32_t pos, uint32_t unused2, uint32_t fail_id);
uint32_t apply_fail(CpsVm *vm, uint32_t fail_id, uint32_t unused, uint32_t pos, uint32_t unused2, uint32_t unused3);

uint32_t step_empty(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)node_id;
    (void)rep;
    [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, fail_id);
}

uint32_t step_lit(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    if (pos < vm->input_len && static_cast<uint8_t>(vm->input[pos]) == n.byte_val) {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos + 1, 0, fail_id);
    }
    [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
}

uint32_t step_any(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)node_id;
    (void)rep;
    if (pos < vm->input_len && vm->input[pos] != '\n') {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos + 1, 0, fail_id);
    }
    [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
}

uint32_t step_class(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    if (pos < vm->input_len) {
        uint8_t c = static_cast<uint8_t>(vm->input[pos]);
        const CharClass &cc = vm->re->classes[n.left];
        if ((cc.bits[c >> 6] >> (c & 63)) & 1ULL) {
            [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos + 1, 0, fail_id);
        }
    }
    [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
}

uint32_t step_anchor_start(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)node_id;
    (void)rep;
    if (pos == 0) {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, fail_id);
    }
    [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
}

uint32_t step_anchor_end(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)node_id;
    (void)rep;
    if (pos == vm->input_len) {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, fail_id);
    }
    [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
}

uint32_t step_seq(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    uint32_t next_cont = push_frame(vm, FRAME_CONT_NODE, 0, 0, n.right, 0, 0, cont_id);
    if (next_cont == NO_ID) return RES_ABORT;
    [[clang::musttail]] return eval_node(vm, n.left, 0, pos, next_cont, fail_id);
}

uint32_t step_alt(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    uint32_t next_fail = push_frame(vm, FRAME_FAIL_ALT, 0, 0, n.right, pos, cont_id, fail_id);
    if (next_fail == NO_ID) return RES_ABORT;
    [[clang::musttail]] return eval_node(vm, n.left, 0, pos, cont_id, next_fail);
}

uint32_t step_repeat(CpsVm *vm, uint32_t node_id, uint32_t rep_count, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    if (++vm->steps >= vm->max_steps) return RES_ABORT;
    const Node &n = vm->re->nodes[node_id];
    if (rep_count < n.min_rep) {
        uint32_t next_cont = push_frame(vm, FRAME_CONT_REPEAT_NEXT, 0, 0, node_id, rep_count + 1, pos, cont_id);
        if (next_cont == NO_ID) return RES_ABORT;
        [[clang::musttail]] return eval_node(vm, n.left, 0, pos, next_cont, fail_id);
    }
    if (rep_count >= n.max_rep) {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, fail_id);
    }
    uint32_t next_fail = push_frame(vm, FRAME_FAIL_RESUME_CONT, 0, 0, cont_id, pos, 0, fail_id);
    if (next_fail == NO_ID) return RES_ABORT;
    uint32_t next_cont = push_frame(vm, FRAME_CONT_REPEAT_GUARD, 0, 0, node_id, rep_count + 1, pos, cont_id);
    if (next_cont == NO_ID) return RES_ABORT;
    [[clang::musttail]] return eval_node(vm, n.left, 0, pos, next_cont, next_fail);
}

uint32_t step_lazy_repeat(CpsVm *vm, uint32_t node_id, uint32_t rep_count, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    if (++vm->steps >= vm->max_steps) return RES_ABORT;
    const Node &n = vm->re->nodes[node_id];
    if (rep_count < n.min_rep) {
        uint32_t next_cont = push_frame(vm, FRAME_CONT_REPEAT_NEXT, 1, 0, node_id, rep_count + 1, pos, cont_id);
        if (next_cont == NO_ID) return RES_ABORT;
        [[clang::musttail]] return eval_node(vm, n.left, 0, pos, next_cont, fail_id);
    }
    if (rep_count >= n.max_rep) {
        [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, fail_id);
    }
    uint32_t next_fail = push_frame(
        vm, FRAME_FAIL_LAZY_MORE, 0, static_cast<uint16_t>(node_id),
        rep_count, pos, cont_id, fail_id
    );
    if (next_fail == NO_ID) return RES_ABORT;
    [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, next_fail);
}

uint32_t step_cap_begin(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    uint8_t gid = vm->re->nodes[node_id].group_id;
    uint32_t prev = vm->cap_start[gid];
    uint32_t next_fail = push_frame(vm, FRAME_FAIL_RESTORE_CAP_START, gid, 0, prev, 0, 0, fail_id);
    if (next_fail == NO_ID) return RES_ABORT;
    vm->cap_start[gid] = pos;
    [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, next_fail);
}

uint32_t step_cap_end(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    uint8_t gid = vm->re->nodes[node_id].group_id;
    uint32_t prev = vm->cap_end[gid];
    uint32_t next_fail = push_frame(vm, FRAME_FAIL_RESTORE_CAP_END, gid, 0, prev, 0, 0, fail_id);
    if (next_fail == NO_ID) return RES_ABORT;
    vm->cap_end[gid] = pos;
    [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos, 0, next_fail);
}

uint32_t step_backref(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    uint8_t gid = vm->re->nodes[node_id].group_id;
    uint32_t cs = vm->cap_start[gid];
    uint32_t ce = vm->cap_end[gid];
    if (cs == NO_ID || ce == NO_ID || ce < cs) {
        [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
    }
    uint32_t clen = ce - cs;
    if (pos + clen > vm->input_len) {
        [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
    }
    for (uint32_t i = 0; i < clen; ++i) {
        if (vm->input[cs + i] != vm->input[pos + i]) {
            [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
        }
    }
    [[clang::musttail]] return apply_cont(vm, cont_id, 0, pos + clen, 0, fail_id);
}

uint32_t step_pos_lookahead(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    uint32_t la_cont = push_frame(vm, FRAME_CONT_POS_LA_PASS, 0, 0, pos, cont_id, fail_id, cont_id);
    if (la_cont == NO_ID) return RES_ABORT;
    uint32_t la_fail = push_frame(vm, FRAME_FAIL_POS_LA_ABORT, 0, 0, fail_id, pos, 0, fail_id);
    if (la_fail == NO_ID) return RES_ABORT;
    [[clang::musttail]] return eval_node(vm, n.left, 0, pos, la_cont, la_fail);
}

uint32_t step_neg_lookahead(CpsVm *vm, uint32_t node_id, uint32_t rep, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    (void)rep;
    const Node &n = vm->re->nodes[node_id];
    uint32_t la_cont = push_frame(vm, FRAME_CONT_NEG_LA_FAIL, 0, 0, fail_id, 0, 0, fail_id);
    if (la_cont == NO_ID) return RES_ABORT;
    uint32_t la_fail = push_frame(vm, FRAME_FAIL_NEG_LA_PASS, 0, 0, pos, cont_id, fail_id, fail_id);
    if (la_fail == NO_ID) return RES_ABORT;
    [[clang::musttail]] return eval_node(vm, n.left, 0, pos, la_cont, la_fail);
}

static constexpr CpsStepFn NODE_TABLE[] = {
    step_empty,         // NODE_EMPTY
    step_lit,           // NODE_LIT
    step_any,           // NODE_ANY
    step_class,         // NODE_CLASS
    step_anchor_start,  // NODE_ANCHOR_START
    step_anchor_end,    // NODE_ANCHOR_END
    step_seq,           // NODE_SEQ
    step_alt,           // NODE_ALT
    step_repeat,        // NODE_REPEAT
    step_lazy_repeat,   // NODE_LAZY_REPEAT
    step_cap_begin,     // NODE_CAP_BEGIN
    step_cap_end,       // NODE_CAP_END
    step_backref,       // NODE_BACKREF
    step_pos_lookahead, // NODE_POS_LOOKAHEAD
    step_neg_lookahead, // NODE_NEG_LOOKAHEAD
};

uint32_t eval_node(CpsVm *vm, uint32_t node_id, uint32_t rep_count, uint32_t pos, uint32_t cont_id, uint32_t fail_id) {
    if (++vm->steps >= vm->max_steps) return RES_ABORT;
    uint8_t k = static_cast<uint8_t>(vm->re->nodes[node_id].kind);
    [[clang::musttail]] return NODE_TABLE[k](vm, node_id, rep_count, pos, cont_id, fail_id);
}

uint32_t apply_cont(CpsVm *vm, uint32_t cont_id, uint32_t unused, uint32_t pos, uint32_t unused2, uint32_t fail_id) {
    (void)unused;
    (void)unused2;
    if (++vm->steps >= vm->max_steps) return RES_ABORT;
    const Frame &f = vm->frames[cont_id];
    switch (f.kind) {
        case FRAME_DONE:
            vm->match_end_pos = pos;
            return RES_MATCH;
        case FRAME_CONT_NODE:
            [[clang::musttail]] return eval_node(vm, f.a, 0, pos, f.next, fail_id);
        case FRAME_CONT_REPEAT_NEXT:
            if (f.aux8 != 0) {
                [[clang::musttail]] return step_lazy_repeat(vm, f.a, f.b, pos, f.next, fail_id);
            }
            [[clang::musttail]] return step_repeat(vm, f.a, f.b, pos, f.next, fail_id);
        case FRAME_CONT_REPEAT_GUARD:
            if (pos == f.c) {
                [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
            }
            [[clang::musttail]] return step_repeat(vm, f.a, f.b, pos, f.next, fail_id);
        case FRAME_CONT_LAZY_GUARD:
            if (pos == f.c) {
                [[clang::musttail]] return apply_fail(vm, fail_id, 0, pos, 0, 0);
            }
            [[clang::musttail]] return step_lazy_repeat(vm, f.a, f.b, pos, f.next, fail_id);
        case FRAME_CONT_POS_LA_PASS:
            [[clang::musttail]] return apply_cont(vm, f.b, 0, f.a, 0, f.c);
        case FRAME_CONT_NEG_LA_FAIL:
            [[clang::musttail]] return apply_fail(vm, f.a, 0, pos, 0, 0);
        default:
            return RES_ABORT;
    }
}

uint32_t apply_fail(CpsVm *vm, uint32_t fail_id, uint32_t unused, uint32_t pos, uint32_t unused2, uint32_t unused3) {
    (void)unused;
    (void)pos;
    (void)unused2;
    (void)unused3;
    if (++vm->steps >= vm->max_steps) return RES_ABORT;
    ++vm->backtracks;
    const Frame &f = vm->frames[fail_id];
    switch (f.kind) {
        case FRAME_FAIL_EXHAUSTED:
            return RES_FAIL;
        case FRAME_FAIL_ALT:
            [[clang::musttail]] return eval_node(vm, f.a, 0, f.b, f.c, f.next);
        case FRAME_FAIL_RESUME_CONT:
            [[clang::musttail]] return apply_cont(vm, f.a, 0, f.b, 0, f.next);
        case FRAME_FAIL_LAZY_MORE: {
            uint32_t node_id = f.aux16;
            uint32_t rep_count = f.a;
            uint32_t saved_pos = f.b;
            uint32_t cont_id = f.c;
            uint32_t next_fail = f.next;
            uint32_t next_cont = push_frame(
                vm, FRAME_CONT_LAZY_GUARD, 0, 0,
                node_id, rep_count + 1, saved_pos, cont_id
            );
            if (next_cont == NO_ID) return RES_ABORT;
            [[clang::musttail]] return eval_node(vm, vm->re->nodes[node_id].left, 0, saved_pos, next_cont, next_fail);
        }
        case FRAME_FAIL_RESTORE_CAP_START:
            vm->cap_start[f.aux8] = f.a;
            [[clang::musttail]] return apply_fail(vm, f.next, 0, 0, 0, 0);
        case FRAME_FAIL_RESTORE_CAP_END:
            vm->cap_end[f.aux8] = f.a;
            [[clang::musttail]] return apply_fail(vm, f.next, 0, 0, 0, 0);
        case FRAME_FAIL_POS_LA_ABORT:
            [[clang::musttail]] return apply_fail(vm, f.a, 0, f.b, 0, 0);
        case FRAME_FAIL_NEG_LA_PASS:
            [[clang::musttail]] return apply_cont(vm, f.b, 0, f.a, 0, f.c);
        default:
            return RES_ABORT;
    }
}

static Frame g_frames[MAX_VM_FRAMES];

} // namespace

MatchResult cps_match_at(const CompiledRegex *re, const char *input, uint32_t len, uint32_t start_pos, uint64_t max_steps) {
    CpsVm vm{};
    vm.re = re;
    vm.input = input;
    vm.input_len = len;
    vm.frames = g_frames;
    vm.frame_top = 0;
    vm.max_frames = MAX_VM_FRAMES;
    vm.match_end_pos = start_pos;
    vm.steps = 0;
    vm.max_steps = max_steps;
    vm.backtracks = 0;

    for (uint32_t i = 0; i < MAX_CAPS; ++i) {
        vm.cap_start[i] = NO_ID;
        vm.cap_end[i] = NO_ID;
    }

    uint32_t done_id = push_frame(&vm, FRAME_DONE, 0, 0, 0, 0, 0, NO_ID);
    uint32_t fail_id = push_frame(&vm, FRAME_FAIL_EXHAUSTED, 0, 0, 0, 0, 0, NO_ID);
    uint32_t status = eval_node(&vm, re->root, 0, start_pos, done_id, fail_id);

    MatchResult res{};
    res.matched = (status == RES_MATCH);
    res.aborted = (status == RES_ABORT);
    res.start_pos = start_pos;
    res.end_pos = res.matched ? vm.match_end_pos : start_pos;
    res.steps = vm.steps;
    res.backtracks = vm.backtracks;
    res.frames_used = vm.frame_top;
    for (uint32_t i = 0; i < MAX_CAPS; ++i) {
        res.cap_start[i] = vm.cap_start[i];
        res.cap_end[i] = vm.cap_end[i];
    }
    return res;
}

MatchResult cps_search(const CompiledRegex *re, const char *input, uint32_t len, uint64_t max_steps) {
    uint64_t total_steps = 0;
    uint64_t total_backtracks = 0;
    for (uint32_t pos = 0; pos <= len; ++pos) {
        MatchResult r = cps_match_at(re, input, len, pos, max_steps);
        total_steps += r.steps;
        total_backtracks += r.backtracks;
        if (r.matched || r.aborted) {
            r.steps = total_steps;
            r.backtracks = total_backtracks;
            return r;
        }
    }
    MatchResult miss{};
    miss.matched = false;
    miss.steps = total_steps;
    miss.backtracks = total_backtracks;
    return miss;
}
