module frame;
import mem;
import object;
import collections;

// CPython-style PyCode, PyFunc, dynamic PyFrameObject, and PyGeneratorObject constructors.

fn PyObj* py_code_new(
    ushort* code_src, usz code_len,
    PyObj** consts_src, usz consts_len,
    PyObj** names_src, usz names_len,
    uint nlocals, uint ncellvars, uint nfreevars, uint argcount,
    bool is_generator
) {
    PyObj* co = object::py_alloc(object::PY_CODE);
    if (co == null) return null;

    if (code_len > 0) {
        co.bytecode = (ushort*)mem::pool_alloc(code_len * ushort::size);
        if (co.bytecode == null) { object::py_decref(co); return null; }
        mem::memcpy(co.bytecode, code_src, code_len * ushort::size);
        co.code_len = code_len;
    }

    if (consts_len > 0) {
        co.items = (PyObj**)mem::pool_calloc(consts_len * usz::size);
        if (co.items == null) { object::py_decref(co); return null; }
        co.len = consts_len;
        co.cap = consts_len;
        for (usz i = 0; i < consts_len; i++) {
            co.items[i] = object::py_incref(consts_src[i]);
        }
    }

    if (names_len > 0) {
        co.names = (PyObj**)mem::pool_calloc(names_len * usz::size);
        if (co.names == null) { object::py_decref(co); return null; }
        co.names_len = names_len;
        for (usz i = 0; i < names_len; i++) {
            co.names[i] = object::py_incref(names_src[i]);
        }
    }

    co.nlocals = nlocals;
    co.ncellvars = ncellvars;
    co.nfreevars = nfreevars;
    co.argcount = argcount;
    co.is_generator = is_generator;
    return co;
}

fn PyObj* py_func_new(PyObj* code, PyObj* globals, PyObj* closure_tuple) {
    PyObj* fn_obj = object::py_alloc(object::PY_FUNC);
    if (fn_obj == null) return null;
    fn_obj.ref_a = object::py_incref(code);
    fn_obj.ref_b = object::py_incref(globals);
    fn_obj.ref_c = object::py_incref(closure_tuple);
    return fn_obj;
}

// Allocate a dynamic PyFrameObject for executing `code` with `args` and optional `closure`.
// Layout of f_locals:
//   [0 .. nlocals-1]                        = fast locals (args copied into [0..argc-1])
//   [nlocals .. nlocals+ncellvars-1]        = newly allocated PyCell objects for cellvars
//   [nlocals+ncellvars .. +nfreevars-1]     = PyCell objects copied from closure_tuple
fn PyObj* py_frame_new(PyObj* code, PyObj* globals, PyObj* closure_tuple, PyObj** args, usz argc, PyObj* back) {
    PyObj* f = object::py_alloc(object::PY_FRAME);
    if (f == null) return null;
    f.ref_a = object::py_incref(code);
    f.ref_b = object::py_incref(globals);
    f.ref_c = object::py_incref(back);
    f.f_ip = 0;
    f.f_sp = 0;
    f.f_nb = 0;

    usz ncopy = argc;
    if (ncopy > (usz)code.nlocals) ncopy = (usz)code.nlocals;
    for (usz i = 0; i < ncopy; i++) {
        f.f_locals[i] = object::py_incref(args[i]);
    }

    // Allocate fresh PyCell objects for each cellvar
    usz cell_base = (usz)code.nlocals;
    for (usz i = 0; i < (usz)code.ncellvars; i++) {
        f.f_locals[cell_base + i] = object::py_cell_new(null);
    }

    // Bind freevar cells from function closure tuple
    usz free_base = cell_base + (usz)code.ncellvars;
    if (closure_tuple != null && closure_tuple.ob_type == object::PY_TUPLE) {
        usz nf = (usz)code.nfreevars;
        if (nf > closure_tuple.len) nf = closure_tuple.len;
        for (usz i = 0; i < nf; i++) {
            f.f_locals[free_base + i] = object::py_incref(closure_tuple.items[i]);
        }
    }
    return f;
}

fn PyObj* py_gen_new(PyObj* f) {
    PyObj* g = object::py_alloc(object::PY_GEN);
    if (g == null) return null;
    g.ref_a = object::py_incref(f);
    g.gi_started = false;
    g.gi_exhausted = false;
    return g;
}

fn void py_dict_clear(PyObj* d) {
    if (d == null || d.ob_type != object::PY_DICT || d.entries == null) return;
    for (usz i = 0; i < d.cap; i++) {
        if (d.entries[i].state == 1) {
            PyObj* k = d.entries[i].key;
            PyObj* v = d.entries[i].val;
            d.entries[i].key = null;
            d.entries[i].val = null;
            d.entries[i].state = 0;
            object::py_decref(k);
            object::py_decref(v);
        } else {
            d.entries[i].state = 0;
        }
    }
    d.len = 0;
    d.dict_used = 0;
}
