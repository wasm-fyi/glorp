#include "beam_vm.hpp"

namespace beam {

void BeamVM::reset() {
    code_len = 0;
    num_procs = 0;
    rq_head = 0;
    rq_tail = 0;
    rq_count = 0;
    total_steps = 0;
    total_messages = 0;
    total_preemptions = 0;
    for (uint32_t i = 0; i < MAX_PROCS; ++i) {
        procs[i].status = PROC_FREE;
        procs[i].pid = i;
    }
}

uint32_t BeamVM::emit(Op op, Arg a, Arg b, Arg c, int32_t imm) {
    uint32_t idx = code_len++;
    code[idx] = {op, a, b, c, imm};
    return idx;
}

void BeamVM::patch_imm(uint32_t idx, int32_t imm) {
    code[idx].imm = imm;
}

void BeamVM::enqueue_pid(uint32_t pid) {
    constexpr uint32_t CAP = MAX_PROCS * 4u;
    if (rq_count >= CAP) return;
    runq[rq_tail] = pid;
    rq_tail = (rq_tail + 1u) % CAP;
    rq_count++;
}

uint32_t BeamVM::dequeue_pid() {
    constexpr uint32_t CAP = MAX_PROCS * 4u;
    if (rq_count == 0u) return UINT32_MAX;
    uint32_t pid = runq[rq_head];
    rq_head = (rq_head + 1u) % CAP;
    rq_count--;
    return pid;
}

uint32_t BeamVM::spawn_proc(uint32_t entry_ip, const Term* args, uint32_t num_args, const ProcHeap* parent_heap, uint32_t heap_words) {
    if (num_procs >= MAX_PROCS) return UINT32_MAX;
    uint32_t pid = num_procs++;
    PCB& p = procs[pid];
    p.pid = pid;
    p.status = PROC_RUNNABLE;
    p.pc = entry_ip;
    p.cp = UINT32_MAX;
    p.reds = REDS_PER_SLICE;
    p.total_reds = 0;
    p.preempts = 0;
    p.sp = 0;
    p.frame_size = 0;
    p.mb_len = 0;
    p.save_pos = 0;
    p.bs_build_bin = TERM_NIL;
    p.exit_reason = TERM_NIL;
    p.result = TERM_NIL;
    p.heap.init(heap_words);
    for (uint32_t i = 0; i < MAX_X_REGS; ++i) p.x[i] = TERM_NIL;
    for (uint32_t i = 0; i < num_args && i < MAX_X_REGS; ++i) {
        if (parent_heap != nullptr) {
            p.x[i] = deep_copy_term(p.heap, *parent_heap, args[i], p.x, i);
        } else {
            p.x[i] = args[i];
        }
    }
    enqueue_pid(pid);
    return pid;
}

Term BeamVM::read_arg(const PCB& p, const Arg& a) const {
    switch (a.kind) {
        case ARG_X:    return p.x[a.val];
        case ARG_Y:    return p.y_stack[p.sp - p.frame_size + static_cast<uint32_t>(a.val)];
        case ARG_INT:  return make_small(a.val);
        case ARG_ATOM: return make_atom(static_cast<uint32_t>(a.val));
        case ARG_PID:  return make_pid(static_cast<uint32_t>(a.val));
        default:       return TERM_NIL;
    }
}

void BeamVM::write_arg(PCB& p, const Arg& dst, Term val) {
    if (dst.kind == ARG_X) {
        p.x[dst.val] = val;
    } else if (dst.kind == ARG_Y) {
        p.y_stack[p.sp - p.frame_size + static_cast<uint32_t>(dst.val)] = val;
    }
}

void BeamVM::ensure_heap_proc(PCB& p, uint32_t words) {
    if (p.heap.hp + words <= p.heap.cap_words) return;
    Term roots[MAX_X_REGS + MAX_Y_STACK + MAX_MAILBOX + 2];
    uint32_t nr = 0;
    for (uint32_t i = 0; i < MAX_X_REGS; ++i) roots[nr++] = p.x[i];
    for (uint32_t i = 0; i < p.sp; ++i) roots[nr++] = p.y_stack[i];
    for (uint32_t i = 0; i < p.mb_len; ++i) roots[nr++] = p.mailbox[i];
    roots[nr++] = p.bs_build_bin;
    roots[nr++] = p.result;

    p.heap.ensure_words(words, roots, nr);

    uint32_t k = 0;
    for (uint32_t i = 0; i < MAX_X_REGS; ++i) p.x[i] = roots[k++];
    for (uint32_t i = 0; i < p.sp; ++i) p.y_stack[i] = roots[k++];
    for (uint32_t i = 0; i < p.mb_len; ++i) p.mailbox[i] = roots[k++];
    p.bs_build_bin = roots[k++];
    p.result = roots[k++];
}

bool BeamVM::step_proc(PCB& p) {
    if (p.pc >= code_len) {
        p.status = PROC_EXITED;
        p.result = p.x[0];
        return false;
    }
    const Instr& ins = code[p.pc++];
    total_steps++;

    switch (ins.op) {
        case OP_NOP:
            break;
        case OP_MOVE:
            write_arg(p, ins.b, read_arg(p, ins.a));
            break;
        case OP_ALLOCATE: {
            uint32_t fs = static_cast<uint32_t>(ins.imm);
            p.y_stack[p.sp++] = make_small(static_cast<int64_t>(p.cp));
            p.y_stack[p.sp++] = make_small(static_cast<int64_t>(p.frame_size));
            for (uint32_t i = 0; i < fs; ++i) p.y_stack[p.sp++] = TERM_NIL;
            p.frame_size = fs;
            break;
        }
        case OP_DEALLOCATE: {
            uint32_t fs = static_cast<uint32_t>(ins.imm);
            p.sp -= fs;
            p.frame_size = static_cast<uint32_t>(small_val(p.y_stack[--p.sp]));
            p.cp = static_cast<uint32_t>(small_val(p.y_stack[--p.sp]));
            break;
        }
        case OP_CALL:
            p.cp = p.pc;
            p.pc = static_cast<uint32_t>(ins.imm);
            p.reds--;
            p.total_reds++;
            break;
        case OP_CALL_LAST: {
            uint32_t fs = static_cast<uint32_t>(ins.a.val);
            if (fs > 0u || p.sp >= 2u) {
                p.sp -= fs;
                p.frame_size = static_cast<uint32_t>(small_val(p.y_stack[--p.sp]));
                p.cp = static_cast<uint32_t>(small_val(p.y_stack[--p.sp]));
            }
            p.pc = static_cast<uint32_t>(ins.imm);
            p.reds--;
            p.total_reds++;
            break;
        }
        case OP_RETURN:
            if (p.cp == UINT32_MAX) {
                p.status = PROC_EXITED;
                p.result = p.x[0];
                return false;
            }
            p.pc = p.cp;
            break;
        case OP_MAKE_FUN: {
            uint32_t arity = static_cast<uint32_t>(ins.a.val);
            uint32_t nf = static_cast<uint32_t>(ins.b.val);
            ensure_heap_proc(p, 3u + nf);
            Term cl = p.heap.alloc_closure(static_cast<uint32_t>(ins.imm), arity, nf);
            uint64_t* cp = p.heap.ptr(cl);
            for (uint32_t i = 0; i < nf; ++i) cp[3u + i] = p.x[i];
            p.x[0] = cl;
            break;
        }
        case OP_CALL_FUN: {
            uint32_t arity = static_cast<uint32_t>(ins.imm);
            Term cl = p.x[arity];
            if (!p.heap.is_closure(cl)) {
                p.status = PROC_EXITED;
                p.exit_reason = make_atom(999);
                return false;
            }
            uint64_t* cp = p.heap.ptr(cl);
            uint32_t nf = static_cast<uint32_t>(box_hdr_val(cp[0]));
            uint32_t entry_ip = static_cast<uint32_t>(cp[1]);
            for (uint32_t i = 0; i < nf; ++i) p.x[arity + i] = cp[3u + i];
            p.cp = p.pc;
            p.pc = entry_ip;
            p.reds--;
            p.total_reds++;
            break;
        }
        case OP_JUMP:
            p.pc = static_cast<uint32_t>(ins.imm);
            p.reds--;
            p.total_reds++;
            break;
        case OP_BIF_ADD:
        case OP_BIF_SUB:
        case OP_BIF_MUL:
        case OP_BIF_DIV:
        case OP_BIF_REM:
        case OP_BIF_BAND:
        case OP_BIF_BOR:
        case OP_BIF_BXOR: {
            int64_t va = small_val(read_arg(p, ins.a));
            int64_t vb = small_val(read_arg(p, ins.b));
            int64_t res = 0;
            if (ins.op == OP_BIF_ADD) res = va + vb;
            else if (ins.op == OP_BIF_SUB) res = va - vb;
            else if (ins.op == OP_BIF_MUL) res = va * vb;
            else if (ins.op == OP_BIF_DIV) res = (vb != 0) ? (va / vb) : 0;
            else if (ins.op == OP_BIF_REM) res = (vb != 0) ? (va % vb) : 0;
            else if (ins.op == OP_BIF_BAND) res = va & vb;
            else if (ins.op == OP_BIF_BOR) res = va | vb;
            else res = va ^ vb;
            write_arg(p, ins.c, make_small(res));
            p.reds--;
            p.total_reds++;
            break;
        }
        case OP_IS_EQ:
            if (!terms_equal(p.heap, read_arg(p, ins.a), p.heap, read_arg(p, ins.b))) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        case OP_IS_NE:
            if (terms_equal(p.heap, read_arg(p, ins.a), p.heap, read_arg(p, ins.b))) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        case OP_IS_LT:
            if (small_val(read_arg(p, ins.a)) >= small_val(read_arg(p, ins.b))) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        case OP_IS_GE:
            if (small_val(read_arg(p, ins.a)) < small_val(read_arg(p, ins.b))) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        case OP_IS_INTEGER:
            if (!is_small(read_arg(p, ins.a))) p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_IS_TUPLE:
            if (!p.heap.is_tuple(read_arg(p, ins.a))) p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_TEST_ARITY: {
            Term t = read_arg(p, ins.a);
            if (!p.heap.is_tuple(t) || p.heap.tuple_arity(t) != static_cast<uint32_t>(ins.b.val)) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        }
        case OP_IS_NONEMPTY_LIST:
            if (!is_cons(read_arg(p, ins.a))) p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_IS_NIL:
            if (!is_nil(read_arg(p, ins.a))) p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_IS_BINARY:
            if (!p.heap.is_binary(read_arg(p, ins.a))) p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_PUT_LIST: {
            ensure_heap_proc(p, 2u);
            Term hd = read_arg(p, ins.a);
            Term tl = read_arg(p, ins.b);
            write_arg(p, ins.c, p.heap.alloc_cons(hd, tl));
            break;
        }
        case OP_GET_LIST: {
            Term lst = read_arg(p, ins.a);
            uint32_t off = heap_off(lst);
            Term hd = p.heap.from_space[off];
            Term tl = p.heap.from_space[off + 1u];
            write_arg(p, ins.b, hd);
            write_arg(p, ins.c, tl);
            break;
        }
        case OP_PUT_TUPLE: {
            uint32_t ar = static_cast<uint32_t>(ins.imm);
            ensure_heap_proc(p, 1u + ar);
            write_arg(p, ins.a, p.heap.alloc_tuple(ar));
            break;
        }
        case OP_PUT_ELEM: {
            Term tup = read_arg(p, ins.a);
            uint32_t idx = static_cast<uint32_t>(ins.b.val);
            p.heap.set_tuple_elem(tup, idx, read_arg(p, ins.c));
            break;
        }
        case OP_GET_TUPLE_ELEM: {
            Term tup = read_arg(p, ins.a);
            uint32_t idx = static_cast<uint32_t>(ins.b.val);
            write_arg(p, ins.c, p.heap.tuple_elem(tup, idx));
            break;
        }
        case OP_BS_INIT_BITS: {
            uint32_t bl = static_cast<uint32_t>(small_val(read_arg(p, ins.a)));
            uint32_t pw = ((bl + 7u) >> 3);
            ensure_heap_proc(p, 1u + ((pw + 7u) >> 3));
            Term b = p.heap.alloc_binary(bl);
            p.bs_build_bin = b;
            write_arg(p, ins.c, b);
            break;
        }
        case OP_BS_PUT_INT: {
            uint32_t bit_pos = static_cast<uint32_t>(small_val(read_arg(p, ins.a)));
            uint32_t bits = static_cast<uint32_t>(small_val(read_arg(p, ins.b)));
            int64_t val = small_val(read_arg(p, ins.c));
            uint8_t* base = nullptr;
            uint32_t off = 0, total = 0;
            bs_resolve_mut(p.heap, p.bs_build_bin, base, off, total);
            if (base != nullptr && bit_pos + bits <= total) {
                bs_put_int(base, off + bit_pos, bits, val, static_cast<uint32_t>(ins.imm));
            }
            break;
        }
        case OP_BS_PUT_BIN: {
            uint32_t bit_pos = static_cast<uint32_t>(small_val(read_arg(p, ins.a)));
            uint32_t bits = static_cast<uint32_t>(small_val(read_arg(p, ins.b)));
            Term src_bin = read_arg(p, ins.c);
            uint8_t* dst_base = nullptr;
            uint32_t dst_off = 0, dst_total = 0;
            bs_resolve_mut(p.heap, p.bs_build_bin, dst_base, dst_off, dst_total);
            uint8_t* src_base = nullptr;
            uint32_t src_off = 0, src_total = 0;
            bs_resolve(p.heap, src_bin, src_base, src_off, src_total);
            if (dst_base != nullptr && src_base != nullptr && bits <= src_total && bit_pos + bits <= dst_total) {
                bs_copy_bits(dst_base, dst_off + bit_pos, src_base, src_off, bits);
            }
            break;
        }
        case OP_BS_START_MATCH: {
            Term src = read_arg(p, ins.a);
            if (!p.heap.is_binary(src)) {
                p.pc = static_cast<uint32_t>(ins.imm);
                break;
            }
            ensure_heap_proc(p, 4u);
            src = read_arg(p, ins.a);
            uint8_t* base = nullptr;
            uint32_t off = 0, bl = 0;
            bs_resolve(p.heap, src, base, off, bl);
            Term ctx = p.heap.alloc_match(src, off, off + bl);
            write_arg(p, ins.c, ctx);
            break;
        }
        case OP_BS_GET_INT: {
            Term ctx = read_arg(p, ins.a);
            uint32_t bits = static_cast<uint32_t>(small_val(read_arg(p, ins.b)));
            uint32_t flags = static_cast<uint32_t>(ins.imm) >> 24;
            uint32_t fail_ip = static_cast<uint32_t>(ins.imm) & 0xFFFFFFu;
            uint64_t* mp = p.heap.ptr(ctx);
            uint8_t* base = nullptr;
            uint32_t base_off = 0, base_len = 0;
            bs_resolve(p.heap, mp[1], base, base_off, base_len);
            uint32_t cur = static_cast<uint32_t>(mp[2]);
            uint32_t end = static_cast<uint32_t>(mp[3]);
            int64_t val = 0;
            if (base == nullptr || !bs_get_int(base, cur, end, bits, flags, val)) {
                p.pc = fail_ip;
            } else {
                mp[2] = cur + bits;
                write_arg(p, ins.c, make_small(val));
            }
            break;
        }
        case OP_BS_GET_BIN: {
            Term ctx = read_arg(p, ins.a);
            int64_t req_bits = small_val(read_arg(p, ins.b));
            uint64_t* mp = p.heap.ptr(ctx);
            uint32_t cur = static_cast<uint32_t>(mp[2]);
            uint32_t end = static_cast<uint32_t>(mp[3]);
            uint32_t bits = (req_bits < 0) ? (end - cur) : static_cast<uint32_t>(req_bits);
            if (cur + bits > end) {
                p.pc = static_cast<uint32_t>(ins.imm);
                break;
            }
            ensure_heap_proc(p, 4u);
            ctx = read_arg(p, ins.a);
            mp = p.heap.ptr(ctx);
            uint8_t* base = nullptr;
            uint32_t base_off = 0, base_len = 0;
            bs_resolve(p.heap, mp[1], base, base_off, base_len);
            Term sub = p.heap.alloc_subbin(mp[1], cur - base_off, bits);
            mp[2] = cur + bits;
            write_arg(p, ins.c, sub);
            break;
        }
        case OP_BS_SKIP_BITS: {
            Term ctx = read_arg(p, ins.a);
            uint32_t bits = static_cast<uint32_t>(small_val(read_arg(p, ins.b)));
            uint64_t* mp = p.heap.ptr(ctx);
            uint32_t cur = static_cast<uint32_t>(mp[2]);
            uint32_t end = static_cast<uint32_t>(mp[3]);
            if (cur + bits > end) {
                p.pc = static_cast<uint32_t>(ins.imm);
            } else {
                mp[2] = cur + bits;
            }
            break;
        }
        case OP_BS_TEST_TAIL: {
            Term ctx = read_arg(p, ins.a);
            uint32_t expected_rem = static_cast<uint32_t>(small_val(read_arg(p, ins.b)));
            uint64_t* mp = p.heap.ptr(ctx);
            uint32_t cur = static_cast<uint32_t>(mp[2]);
            uint32_t end = static_cast<uint32_t>(mp[3]);
            if (end - cur != expected_rem) {
                p.pc = static_cast<uint32_t>(ins.imm);
            }
            break;
        }
        case OP_SELF:
            write_arg(p, ins.a, make_pid(p.pid));
            break;
        case OP_SPAWN: {
            uint32_t nargs = static_cast<uint32_t>(ins.a.val);
            uint32_t child = spawn_proc(static_cast<uint32_t>(ins.imm), p.x, nargs, &p.heap, p.heap.cap_words);
            write_arg(p, ins.b, make_pid(child));
            p.reds--;
            p.total_reds++;
            break;
        }
        case OP_SEND: {
            Term tpid = read_arg(p, ins.a);
            Term msg = read_arg(p, ins.b);
            if (is_pid(tpid)) {
                uint32_t dst_id = pid_val(tpid);
                if (dst_id < num_procs && procs[dst_id].status != PROC_EXITED && procs[dst_id].mb_len < MAX_MAILBOX) {
                    PCB& dst = procs[dst_id];
                    Term dst_roots[MAX_X_REGS + MAX_Y_STACK + MAX_MAILBOX + 2];
                    uint32_t nr = 0;
                    for (uint32_t i = 0; i < MAX_X_REGS; ++i) dst_roots[nr++] = dst.x[i];
                    for (uint32_t i = 0; i < dst.sp; ++i) dst_roots[nr++] = dst.y_stack[i];
                    for (uint32_t i = 0; i < dst.mb_len; ++i) dst_roots[nr++] = dst.mailbox[i];
                    dst_roots[nr++] = dst.bs_build_bin;
                    dst_roots[nr++] = dst.result;

                    Term copied = deep_copy_term(dst.heap, p.heap, msg, dst_roots, nr);

                    uint32_t k = 0;
                    for (uint32_t i = 0; i < MAX_X_REGS; ++i) dst.x[i] = dst_roots[k++];
                    for (uint32_t i = 0; i < dst.sp; ++i) dst.y_stack[i] = dst_roots[k++];
                    for (uint32_t i = 0; i < dst.mb_len; ++i) dst.mailbox[i] = dst_roots[k++];
                    dst.bs_build_bin = dst_roots[k++];
                    dst.result = dst_roots[k++];

                    dst.mailbox[dst.mb_len++] = copied;
                    total_messages++;
                    if (dst.status == PROC_WAITING) {
                        dst.status = PROC_RUNNABLE;
                        enqueue_pid(dst.pid);
                    }
                }
            }
            p.reds--;
            p.total_reds++;
            break;
        }
        case OP_LOOP_REC:
            if (p.save_pos >= p.mb_len) {
                p.pc = static_cast<uint32_t>(ins.imm);
            } else {
                p.x[0] = p.mailbox[p.save_pos];
            }
            p.reds--;
            p.total_reds++;
            break;
        case OP_LOOP_REC_END:
            p.save_pos++;
            p.pc = static_cast<uint32_t>(ins.imm);
            break;
        case OP_REMOVE_MSG:
            if (p.save_pos < p.mb_len) {
                for (uint32_t i = p.save_pos; i + 1u < p.mb_len; ++i) {
                    p.mailbox[i] = p.mailbox[i + 1u];
                }
                p.mb_len--;
                p.save_pos = 0;
            }
            break;
        case OP_WAIT:
            p.pc = static_cast<uint32_t>(ins.imm);
            p.status = PROC_WAITING;
            return false;
        case OP_EXIT:
            p.status = PROC_EXITED;
            p.exit_reason = make_atom(static_cast<uint32_t>(ins.imm));
            p.result = p.x[0];
            return false;
    }

    if (p.reds <= 0 && p.status == PROC_RUNNABLE) {
        p.preempts++;
        total_preemptions++;
        p.reds = REDS_PER_SLICE;
        enqueue_pid(p.pid);
        return false;
    }
    return true;
}

bool BeamVM::run(uint64_t max_steps) {
    while (rq_count > 0u && total_steps < max_steps) {
        uint32_t pid = dequeue_pid();
        if (pid >= num_procs) break;
        PCB& p = procs[pid];
        if (p.status != PROC_RUNNABLE) continue;
        p.reds = REDS_PER_SLICE;
        while (p.status == PROC_RUNNABLE && total_steps < max_steps) {
            if (!step_proc(p)) break;
        }
    }
    return rq_count == 0u;
}

uint64_t BeamVM::hash_vm_state(uint64_t seed) const {
    auto mix = [&](uint64_t v) {
        seed ^= v;
        seed *= 1099511628211ULL;
    };
    mix(num_procs);
    mix(total_steps);
    mix(total_messages);
    mix(total_preemptions);
    for (uint32_t i = 0; i < num_procs; ++i) {
        const PCB& p = procs[i];
        mix(p.pid);
        mix(p.status);
        mix(p.total_reds);
        mix(p.preempts);
        mix(p.heap.gc_count);
        seed = hash_term(p.heap, p.result, seed);
    }
    return seed;
}

} // namespace beam
