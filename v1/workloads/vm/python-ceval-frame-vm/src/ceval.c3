module ceval;
import mem;
import object;
import collections;
import frame;

// CPython-style Stack-Based Bytecode Evaluation Loop (ceval.c)
// 16-bit wordcode format: (opcode << 8) | oparg

const uint OP_POP_TOP             = 1;
const uint OP_ROT_TWO             = 2;
const uint OP_ROT_THREE           = 3;
const uint OP_DUP_TOP             = 4;
const uint OP_UNARY_NEGATIVE      = 11;
const uint OP_UNARY_NOT           = 12;
const uint OP_UNARY_INVERT        = 15;
const uint OP_BINARY_MULTIPLY     = 20;
const uint OP_BINARY_MODULO       = 22;
const uint OP_BINARY_ADD          = 23;
const uint OP_BINARY_SUBTRACT     = 24;
const uint OP_BINARY_SUBSCR       = 25;
const uint OP_BINARY_FLOOR_DIVIDE = 26;
const uint OP_STORE_SUBSCR        = 60;
const uint OP_BINARY_LSHIFT       = 62;
const uint OP_BINARY_RSHIFT       = 63;
const uint OP_BINARY_AND          = 64;
const uint OP_BINARY_XOR          = 65;
const uint OP_BINARY_OR           = 66;
const uint OP_GET_ITER            = 68;
const uint OP_RETURN_VALUE        = 83;
const uint OP_YIELD_VALUE         = 86;
const uint OP_POP_BLOCK           = 87;
const uint OP_STORE_GLOBAL        = 97;
const uint OP_LOAD_CONST          = 100;
const uint OP_BUILD_TUPLE         = 102;
const uint OP_BUILD_LIST          = 103;
const uint OP_BUILD_MAP           = 105;
const uint OP_COMPARE_OP          = 107;
const uint OP_JUMP_FORWARD        = 110;
const uint OP_JUMP_ABSOLUTE       = 113;
const uint OP_POP_JUMP_IF_FALSE   = 114;
const uint OP_POP_JUMP_IF_TRUE    = 115;
const uint OP_LOAD_GLOBAL         = 116;
const uint OP_SETUP_EXCEPT        = 121;
const uint OP_LOAD_FAST           = 124;
const uint OP_STORE_FAST          = 125;
const uint OP_RAISE_EXC           = 130;
const uint OP_CALL_FUNCTION       = 131;
const uint OP_MAKE_FUNCTION       = 132;
const uint OP_LOAD_CLOSURE        = 135;
const uint OP_LOAD_DEREF          = 136;
const uint OP_STORE_DEREF         = 137;
const uint OP_FOR_ITER            = 93;
const uint OP_LIST_APPEND         = 145;
const uint OP_CALL_BUILTIN        = 146;

// Compare ops
const uint CMP_LT     = 0;
const uint CMP_LE     = 1;
const uint CMP_EQ     = 2;
const uint CMP_NE     = 3;
const uint CMP_GT     = 4;
const uint CMP_GE     = 5;
const uint CMP_IN     = 6;
const uint CMP_NOT_IN = 7;
const uint CMP_IS     = 8;
const uint CMP_IS_NOT = 9;

// Builtin IDs for OP_CALL_BUILTIN (oparg = (builtin_id << 4) | argc)
const uint BI_RANGE  = 1;
const uint BI_LEN    = 2;
const uint BI_NEXT   = 3;
const uint BI_SEND   = 4;
const uint BI_APPEND = 5;
const uint BI_POP    = 6;
const uint BI_DICT_GET = 7;

const uint EVAL_RETURN = 0;
const uint EVAL_YIELD  = 1;
const uint EVAL_EXC    = 2;

ulong g_instr_count = 0;
ulong g_yield_count = 0;
ulong g_frame_calls = 0;
ulong g_exc_catches = 0;

fn void ceval_reset_stats() {
    g_instr_count = 0;
    g_yield_count = 0;
    g_frame_calls = 0;
    g_exc_catches = 0;
    collections::g_dict_resizes = 0;
}

fn ushort ins(uint op, uint arg) {
    return (ushort)(((op & 0xff) << 8) | (arg & 0xff));
}

fn void stack_push(PyObj* f, PyObj* owned_obj) {
    f.f_stack[f.f_sp++] = owned_obj;
}

fn PyObj* stack_pop(PyObj* f) {
    f.f_sp--;
    PyObj* v = f.f_stack[f.f_sp];
    f.f_stack[f.f_sp] = null;
    return v;
}

fn bool handle_exception(PyObj* f, uint exc_code) {
    if (f.f_nb == 0) return false;
    f.f_nb--;
    TryBlock blk = f.f_blocks[f.f_nb];
    while (f.f_sp > blk.stack_level) {
        PyObj* v = stack_pop(f);
        object::py_decref(v);
    }
    stack_push(f, object::py_int_new((long)exc_code));
    f.f_ip = blk.handler_ip;
    g_exc_catches++;
    return true;
}

// Resume a generator with `send_val` (borrowed; pass py_none() for next()).
// Returns EVAL_YIELD (*out_val = yielded owned ref), EVAL_RETURN (exhausted -> EXC_STOP_ITER), or EVAL_EXC.
fn uint gen_send(PyObj* gen, PyObj* send_val, PyObj** out_val, uint* out_exc) {
    if (gen.gi_exhausted) {
        *out_val = null;
        *out_exc = object::EXC_STOP_ITER;
        return EVAL_EXC;
    }
    PyObj* gf = gen.ref_a;
    if (gen.gi_started) {
        // Push the sent value as the result of the suspended YIELD_VALUE expression!
        stack_push(gf, object::py_incref(send_val));
    } else {
        gen.gi_started = true;
    }
    uint st = eval_frame(gf, out_val, out_exc);
    if (st == EVAL_YIELD) {
        g_yield_count++;
        return EVAL_YIELD;
    }
    if (st == EVAL_RETURN) {
        // Generator returned -> discard return value, mark exhausted, raise StopIteration
        object::py_decref(*out_val);
        *out_val = null;
        gen.gi_exhausted = true;
        *out_exc = object::EXC_STOP_ITER;
        return EVAL_EXC;
    }
    gen.gi_exhausted = true;
    return EVAL_EXC;
}

fn uint invoke_callable(PyObj* callee, PyObj** args, usz argc, PyObj* caller_frame, PyObj** out_val, uint* out_exc) {
    if (callee == null || callee.ob_type != object::PY_FUNC) {
        *out_exc = object::EXC_TYPE_ERROR;
        return EVAL_EXC;
    }
    PyObj* code = callee.ref_a;
    PyObj* globals = callee.ref_b;
    PyObj* closure = callee.ref_c;

    PyObj* nf = frame::py_frame_new(code, globals, closure, args, argc, caller_frame);
    if (nf == null) {
        *out_exc = object::EXC_VALUE_ERROR;
        return EVAL_EXC;
    }
    g_frame_calls++;

    if (code.is_generator) {
        PyObj* gen = frame::py_gen_new(nf);
        object::py_decref(nf); // gen owns the frame ref now
        if (gen == null) {
            *out_exc = object::EXC_VALUE_ERROR;
            return EVAL_EXC;
        }
        *out_val = gen;
        return EVAL_RETURN;
    }

    uint st = eval_frame(nf, out_val, out_exc);
    object::py_decref(nf);
    return st;
}

fn uint eval_frame(PyObj* f, PyObj** out_val, uint* out_exc) {
    PyObj* code = f.ref_a;
    PyObj* globals = f.ref_b;
    *out_val = null;
    *out_exc = object::EXC_NONE;

    while ((usz)f.f_ip < code.code_len) {
        ushort word = code.bytecode[f.f_ip++];
        uint op = (uint)(word >> 8);
        uint arg = (uint)(word & 0xff);
        g_instr_count++;

        switch (op) {
            case OP_POP_TOP:
                PyObj* v = stack_pop(f);
                object::py_decref(v);

            case OP_ROT_TWO:
                PyObj* a = f.f_stack[f.f_sp - 1];
                f.f_stack[f.f_sp - 1] = f.f_stack[f.f_sp - 2];
                f.f_stack[f.f_sp - 2] = a;

            case OP_ROT_THREE:
                PyObj* top = f.f_stack[f.f_sp - 1];
                f.f_stack[f.f_sp - 1] = f.f_stack[f.f_sp - 2];
                f.f_stack[f.f_sp - 2] = f.f_stack[f.f_sp - 3];
                f.f_stack[f.f_sp - 3] = top;

            case OP_DUP_TOP:
                stack_push(f, object::py_incref(f.f_stack[f.f_sp - 1]));

            case OP_UNARY_NEGATIVE:
                PyObj* x = stack_pop(f);
                long r = -x.int_val;
                object::py_decref(x);
                stack_push(f, object::py_int_new(r));

            case OP_UNARY_NOT:
                PyObj* x = stack_pop(f);
                bool b = !object::py_truthy(x);
                object::py_decref(x);
                stack_push(f, object::py_bool(b));

            case OP_UNARY_INVERT:
                PyObj* x = stack_pop(f);
                long r = ~x.int_val;
                object::py_decref(x);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_ADD:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                PyObj* res = null;
                if (a.ob_type == object::PY_STR && b.ob_type == object::PY_STR) {
                    res = collections::py_str_concat(a, b);
                } else {
                    res = object::py_int_new(a.int_val + b.int_val);
                }
                object::py_decref(a);
                object::py_decref(b);
                stack_push(f, res);

            case OP_BINARY_SUBTRACT:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val - b.int_val;
                object::py_decref(a);
                object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_MULTIPLY:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val * b.int_val;
                object::py_decref(a);
                object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_FLOOR_DIVIDE:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long bv = b.int_val;
                long av = a.int_val;
                object::py_decref(a);
                object::py_decref(b);
                if (bv == 0) {
                    if (handle_exception(f, object::EXC_ZERO_DIV)) continue;
                    *out_exc = object::EXC_ZERO_DIV;
                    return EVAL_EXC;
                }
                long q = av / bv;
                long rem = av % bv;
                if (rem != 0 && ((av < 0) != (bv < 0))) q--;
                stack_push(f, object::py_int_new(q));

            case OP_BINARY_MODULO:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long bv = b.int_val;
                long av = a.int_val;
                object::py_decref(a);
                object::py_decref(b);
                if (bv == 0) {
                    if (handle_exception(f, object::EXC_ZERO_DIV)) continue;
                    *out_exc = object::EXC_ZERO_DIV;
                    return EVAL_EXC;
                }
                long rem = av % bv;
                if (rem != 0 && ((rem < 0) != (bv < 0))) rem += bv;
                stack_push(f, object::py_int_new(rem));

            case OP_BINARY_LSHIFT:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val << (uint)(b.int_val & 63);
                object::py_decref(a); object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_RSHIFT:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val >> (uint)(b.int_val & 63);
                object::py_decref(a); object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_AND:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val & b.int_val;
                object::py_decref(a); object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_XOR:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val ^ b.int_val;
                object::py_decref(a); object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_OR:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                long r = a.int_val | b.int_val;
                object::py_decref(a); object::py_decref(b);
                stack_push(f, object::py_int_new(r));

            case OP_BINARY_SUBSCR:
                PyObj* key = stack_pop(f);
                PyObj* obj = stack_pop(f);
                PyObj* res = null;
                uint err = object::EXC_NONE;
                if (obj.ob_type == object::PY_LIST || obj.ob_type == object::PY_TUPLE) {
                    usz idx = 0;
                    if (collections::py_list_index(obj, key.int_val, &idx)) {
                        res = object::py_incref(obj.items[idx]);
                    } else {
                        err = object::EXC_INDEX_ERROR;
                    }
                } else if (obj.ob_type == object::PY_DICT) {
                    PyObj* bv = collections::py_dict_get_borrowed(obj, key);
                    if (bv != null) {
                        res = object::py_incref(bv);
                    } else {
                        err = object::EXC_KEY_ERROR;
                    }
                } else {
                    err = object::EXC_TYPE_ERROR;
                }
                object::py_decref(key);
                object::py_decref(obj);
                if (err != object::EXC_NONE) {
                    if (handle_exception(f, err)) continue;
                    *out_exc = err;
                    return EVAL_EXC;
                }
                stack_push(f, res);

            case OP_STORE_SUBSCR:
                PyObj* key = stack_pop(f);
                PyObj* obj = stack_pop(f);
                PyObj* val = stack_pop(f);
                uint err = object::EXC_NONE;
                if (obj.ob_type == object::PY_LIST) {
                    usz idx = 0;
                    if (collections::py_list_index(obj, key.int_val, &idx)) {
                        PyObj* old = obj.items[idx];
                        obj.items[idx] = object::py_incref(val);
                        object::py_decref(old);
                    } else {
                        err = object::EXC_INDEX_ERROR;
                    }
                } else if (obj.ob_type == object::PY_DICT) {
                    collections::py_dict_set(obj, key, val);
                } else {
                    err = object::EXC_TYPE_ERROR;
                }
                object::py_decref(key);
                object::py_decref(obj);
                object::py_decref(val);
                if (err != object::EXC_NONE) {
                    if (handle_exception(f, err)) continue;
                    *out_exc = err;
                    return EVAL_EXC;
                }

            case OP_COMPARE_OP:
                PyObj* b = stack_pop(f);
                PyObj* a = stack_pop(f);
                bool res = false;
                switch (arg) {
                    case CMP_LT: res = a.int_val < b.int_val;
                    case CMP_LE: res = a.int_val <= b.int_val;
                    case CMP_EQ: res = object::py_equal(a, b);
                    case CMP_NE: res = !object::py_equal(a, b);
                    case CMP_GT: res = a.int_val > b.int_val;
                    case CMP_GE: res = a.int_val >= b.int_val;
                    case CMP_IN:
                        if (b.ob_type == object::PY_DICT) {
                            res = collections::py_dict_get_borrowed(b, a) != null;
                        } else if (b.ob_type == object::PY_LIST || b.ob_type == object::PY_TUPLE) {
                            for (usz i = 0; i < b.len; i++) {
                                if (object::py_equal(a, b.items[i])) { res = true; break; }
                            }
                        }
                    case CMP_NOT_IN:
                        bool found = false;
                        if (b.ob_type == object::PY_DICT) {
                            found = collections::py_dict_get_borrowed(b, a) != null;
                        }
                        res = !found;
                    case CMP_IS:     res = (a == b);
                    case CMP_IS_NOT: res = (a != b);
                    default: break;
                }
                object::py_decref(a);
                object::py_decref(b);
                stack_push(f, object::py_bool(res));

            case OP_LOAD_CONST:
                stack_push(f, object::py_incref(code.items[arg]));

            case OP_LOAD_FAST:
                stack_push(f, object::py_incref(f.f_locals[arg]));

            case OP_STORE_FAST:
                PyObj* v = stack_pop(f);
                PyObj* old = f.f_locals[arg];
                f.f_locals[arg] = v;
                object::py_decref(old);

            case OP_LOAD_GLOBAL:
                PyObj* name = code.names[arg];
                PyObj* bv = collections::py_dict_get_borrowed(globals, name);
                if (bv == null) {
                    if (handle_exception(f, object::EXC_KEY_ERROR)) continue;
                    *out_exc = object::EXC_KEY_ERROR;
                    return EVAL_EXC;
                }
                stack_push(f, object::py_incref(bv));

            case OP_STORE_GLOBAL:
                PyObj* v = stack_pop(f);
                PyObj* name = code.names[arg];
                collections::py_dict_set(globals, name, v);
                object::py_decref(v);

            case OP_LOAD_CLOSURE:
                // arg is index into cellvars/freevars starting at code.nlocals
                stack_push(f, object::py_incref(f.f_locals[code.nlocals + arg]));

            case OP_LOAD_DEREF:
                PyObj* cell = f.f_locals[code.nlocals + arg];
                stack_push(f, object::py_incref(cell.ref_a));

            case OP_STORE_DEREF:
                PyObj* v = stack_pop(f);
                PyObj* cell = f.f_locals[code.nlocals + arg];
                PyObj* old = cell.ref_a;
                cell.ref_a = v;
                object::py_decref(old);

            case OP_BUILD_TUPLE:
                PyObj* tup = collections::py_tuple_new(arg);
                for (usz i = arg; i > 0; i--) {
                    tup.items[i - 1] = stack_pop(f); // transfer ref
                }
                stack_push(f, tup);

            case OP_BUILD_LIST:
                PyObj* lst = collections::py_list_new(arg >= 4 ? arg : 4);
                PyObj*[16] tmp;
                for (usz i = arg; i > 0; i--) {
                    tmp[i - 1] = stack_pop(f);
                }
                for (usz i = 0; i < arg; i++) {
                    collections::py_list_append(lst, tmp[i]);
                    object::py_decref(tmp[i]);
                }
                stack_push(f, lst);

            case OP_BUILD_MAP:
                PyObj* d = collections::py_dict_new(arg >= 4 ? arg * 2 : 8);
                for (usz i = 0; i < arg; i++) {
                    PyObj* v = stack_pop(f);
                    PyObj* k = stack_pop(f);
                    collections::py_dict_set(d, k, v);
                    object::py_decref(k);
                    object::py_decref(v);
                }
                stack_push(f, d);

            case OP_LIST_APPEND:
                PyObj* item = stack_pop(f);
                PyObj* lst = f.f_stack[f.f_sp - arg];
                collections::py_list_append(lst, item);
                object::py_decref(item);

            case OP_JUMP_FORWARD:
                f.f_ip += arg;

            case OP_JUMP_ABSOLUTE:
                f.f_ip = arg;

            case OP_POP_JUMP_IF_FALSE:
                PyObj* cond = stack_pop(f);
                bool t = object::py_truthy(cond);
                object::py_decref(cond);
                if (!t) f.f_ip = arg;

            case OP_POP_JUMP_IF_TRUE:
                PyObj* cond = stack_pop(f);
                bool t = object::py_truthy(cond);
                object::py_decref(cond);
                if (t) f.f_ip = arg;

            case OP_GET_ITER:
                PyObj* obj = stack_pop(f);
                PyObj* it = collections::py_iter_from(obj);
                object::py_decref(obj);
                if (it == null) {
                    if (handle_exception(f, object::EXC_TYPE_ERROR)) continue;
                    *out_exc = object::EXC_TYPE_ERROR;
                    return EVAL_EXC;
                }
                stack_push(f, it);

            case OP_FOR_ITER:
                PyObj* it = f.f_stack[f.f_sp - 1];
                if (it.ob_type == object::PY_GEN) {
                    PyObj* yval = null;
                    uint exc = object::EXC_NONE;
                    uint st = gen_send(it, object::py_none(), &yval, &exc);
                    if (st == EVAL_YIELD) {
                        stack_push(f, yval);
                    } else if (st == EVAL_EXC && exc == object::EXC_STOP_ITER) {
                        PyObj* done_it = stack_pop(f);
                        object::py_decref(done_it);
                        f.f_ip += arg;
                    } else {
                        if (handle_exception(f, exc)) continue;
                        *out_exc = exc;
                        return EVAL_EXC;
                    }
                } else {
                    PyObj* nxt = collections::py_iter_next_native(it);
                    if (nxt != null) {
                        stack_push(f, nxt);
                    } else {
                        PyObj* done_it = stack_pop(f);
                        object::py_decref(done_it);
                        f.f_ip += arg;
                    }
                }

            case OP_MAKE_FUNCTION:
                // arg & 1 => closure tuple is on stack below code
                PyObj* fn_code = stack_pop(f);
                PyObj* clos = null;
                if ((arg & 1) != 0) {
                    clos = stack_pop(f);
                }
                PyObj* fn_obj = frame::py_func_new(fn_code, globals, clos);
                object::py_decref(fn_code);
                object::py_decref(clos);
                stack_push(f, fn_obj);

            case OP_CALL_FUNCTION:
                PyObj*[8] call_args;
                for (usz i = arg; i > 0; i--) {
                    call_args[i - 1] = stack_pop(f);
                }
                PyObj* callee = stack_pop(f);
                PyObj* ret = null;
                uint exc = object::EXC_NONE;
                uint st = invoke_callable(callee, &call_args[0], arg, f, &ret, &exc);
                object::py_decref(callee);
                for (usz i = 0; i < arg; i++) {
                    object::py_decref(call_args[i]);
                }
                if (st == EVAL_EXC) {
                    if (handle_exception(f, exc)) continue;
                    *out_exc = exc;
                    return EVAL_EXC;
                }
                stack_push(f, ret);

            case OP_CALL_BUILTIN:
                uint bid = arg >> 4;
                uint argc = arg & 0xf;
                PyObj*[4] bargs;
                for (usz i = argc; i > 0; i--) {
                    bargs[i - 1] = stack_pop(f);
                }
                PyObj* bres = null;
                uint bexc = object::EXC_NONE;
                switch (bid) {
                    case BI_RANGE:
                        if (argc == 1) {
                            bres = collections::py_iter_range(0, bargs[0].int_val, 1);
                        } else if (argc == 2) {
                            bres = collections::py_iter_range(bargs[0].int_val, bargs[1].int_val, 1);
                        } else {
                            bres = collections::py_iter_range(bargs[0].int_val, bargs[1].int_val, bargs[2].int_val);
                        }
                    case BI_LEN:
                        bres = object::py_int_new((long)bargs[0].len);
                    case BI_NEXT:
                        if (bargs[0].ob_type == object::PY_GEN) {
                            uint st = gen_send(bargs[0], object::py_none(), &bres, &bexc);
                            if (st != EVAL_YIELD && bexc == object::EXC_NONE) bexc = object::EXC_STOP_ITER;
                        } else {
                            bres = collections::py_iter_next_native(bargs[0]);
                            if (bres == null) bexc = object::EXC_STOP_ITER;
                        }
                    case BI_SEND:
                        if (bargs[0].ob_type == object::PY_GEN) {
                            uint st = gen_send(bargs[0], bargs[1], &bres, &bexc);
                            if (st != EVAL_YIELD && bexc == object::EXC_NONE) bexc = object::EXC_STOP_ITER;
                        } else {
                            bexc = object::EXC_TYPE_ERROR;
                        }
                    case BI_APPEND:
                        collections::py_list_append(bargs[0], bargs[1]);
                        bres = object::py_none();
                    case BI_POP:
                        bres = collections::py_list_pop(bargs[0]);
                        if (bres == null) bexc = object::EXC_INDEX_ERROR;
                    case BI_DICT_GET:
                        PyObj* bv = collections::py_dict_get_borrowed(bargs[0], bargs[1]);
                        if (bv != null) {
                            bres = object::py_incref(bv);
                        } else if (argc >= 3) {
                            bres = object::py_incref(bargs[2]);
                        } else {
                            bres = object::py_none();
                        }
                    default:
                        bexc = object::EXC_TYPE_ERROR;
                }
                for (usz i = 0; i < argc; i++) object::py_decref(bargs[i]);
                if (bexc != object::EXC_NONE) {
                    if (handle_exception(f, bexc)) continue;
                    *out_exc = bexc;
                    return EVAL_EXC;
                }
                stack_push(f, bres);

            case OP_SETUP_EXCEPT:
                f.f_blocks[f.f_nb].handler_ip = f.f_ip + arg;
                f.f_blocks[f.f_nb].stack_level = f.f_sp;
                f.f_nb++;

            case OP_POP_BLOCK:
                if (f.f_nb > 0) f.f_nb--;

            case OP_RAISE_EXC:
                if (handle_exception(f, arg)) continue;
                *out_exc = arg;
                return EVAL_EXC;

            case OP_YIELD_VALUE:
                *out_val = stack_pop(f);
                return EVAL_YIELD;

            case OP_RETURN_VALUE:
                *out_val = stack_pop(f);
                return EVAL_RETURN;

            default:
                *out_exc = object::EXC_VALUE_ERROR;
                return EVAL_EXC;
        }
    }

    *out_val = object::py_none();
    return EVAL_RETURN;
}
