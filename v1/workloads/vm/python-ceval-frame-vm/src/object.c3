module object;
import mem;

// CPython-style reference-counted PyObject core + type tags & deallocation dispatch.

const uint PY_NONE  = 0;
const uint PY_BOOL  = 1;
const uint PY_INT   = 2;
const uint PY_STR   = 3;
const uint PY_TUPLE = 4;
const uint PY_LIST  = 5;
const uint PY_DICT  = 6;
const uint PY_CELL  = 7;
const uint PY_CODE  = 8;
const uint PY_FUNC  = 9;
const uint PY_FRAME = 10;
const uint PY_GEN   = 11;
const uint PY_ITER  = 12;

const uint EXC_NONE         = 0;
const uint EXC_STOP_ITER    = 1;
const uint EXC_KEY_ERROR    = 2;
const uint EXC_ZERO_DIV     = 3;
const uint EXC_INDEX_ERROR  = 4;
const uint EXC_TYPE_ERROR   = 5;
const uint EXC_VALUE_ERROR  = 6;

const uint ITER_LIST  = 1;
const uint ITER_TUPLE = 2;
const uint ITER_RANGE = 3;
const uint ITER_DICT  = 4;

struct DictEntry {
    char state; // 0 = empty, 1 = active, 2 = dummy tombstone
    ulong hash;
    PyObj* key;
    PyObj* val;
}

struct TryBlock {
    uint handler_ip;
    uint stack_level;
}

const usz MAX_FRAME_LOCALS = 24;
const usz MAX_FRAME_STACK  = 32;
const usz MAX_TRY_BLOCKS   = 8;

// Unified CPython-style PyObject with exact ob_refcnt header.
// Type-specific payloads are stored in compact fields or pool-allocated backing arrays.
struct PyObj {
    int ob_refcnt;
    uint ob_type;
    bool immortal;

    // Scalar / String / Cell / Iter fields
    long int_val;
    ulong hash_val;
    char* str_data;
    usz len;
    usz cap;

    // Container / Object reference pointers
    PyObj** items;      // Tuple / List / Code consts
    DictEntry* entries; // Dict open-addressing table
    usz dict_used;      // active + dummy slots
    PyObj* ref_a;       // Cell.val / Func.code / Iter.target / Gen.frame / Frame.code
    PyObj* ref_b;       // Func.globals / Frame.globals
    PyObj* ref_c;       // Func.closure (PyTuple of PyCell) / Frame.back

    // Code fields
    ushort* bytecode;
    usz code_len;
    uint nlocals;
    uint ncellvars;
    uint nfreevars;
    uint argcount;
    bool is_generator;
    PyObj** names;
    usz names_len;

    // Range / Iter cursor
    long iter_cur;
    long iter_stop;
    long iter_step;
    uint iter_kind;

    // Frame execution state (heap-allocated & refcounted for generators!)
    uint f_ip;
    uint f_sp;
    uint f_nb;
    PyObj*[MAX_FRAME_LOCALS] f_locals;
    PyObj*[MAX_FRAME_STACK] f_stack;
    TryBlock[MAX_TRY_BLOCKS] f_blocks;

    // Generator state
    bool gi_started;
    bool gi_exhausted;
}

// Immortal singletons
PyObj g_none_obj;
PyObj g_true_obj;
PyObj g_false_obj;

// Refcount & allocation telemetry (checked for zero leaks!)
long g_live_objs = 0;
ulong g_total_allocs = 0;
ulong g_total_deallocs = 0;
ulong g_total_increfs = 0;
ulong g_total_decrefs = 0;

fn void runtime_reset() {
    mem::heap_reset();
    g_live_objs = 0;
    g_total_allocs = 0;
    g_total_deallocs = 0;
    g_total_increfs = 0;
    g_total_decrefs = 0;

    mem::memset(&g_none_obj, 0, PyObj::size);
    g_none_obj.ob_refcnt = 1;
    g_none_obj.ob_type = PY_NONE;
    g_none_obj.immortal = true;

    mem::memset(&g_true_obj, 0, PyObj::size);
    g_true_obj.ob_refcnt = 1;
    g_true_obj.ob_type = PY_BOOL;
    g_true_obj.int_val = 1;
    g_true_obj.immortal = true;

    mem::memset(&g_false_obj, 0, PyObj::size);
    g_false_obj.ob_refcnt = 1;
    g_false_obj.ob_type = PY_BOOL;
    g_false_obj.int_val = 0;
    g_false_obj.immortal = true;
}

fn PyObj* py_none() { return &g_none_obj; }
fn PyObj* py_bool(bool b) { return b ? &g_true_obj : &g_false_obj; }

fn PyObj* py_alloc(uint typ) {
    PyObj* o = (PyObj*)mem::pool_calloc(PyObj::size);
    if (o == null) return null;
    o.ob_refcnt = 1;
    o.ob_type = typ;
    o.immortal = false;
    g_live_objs++;
    g_total_allocs++;
    return o;
}

fn PyObj* py_incref(PyObj* o) {
    if (o != null && !o.immortal) {
        o.ob_refcnt++;
        g_total_increfs++;
    }
    return o;
}

fn void py_dealloc(PyObj* o) {
    switch (o.ob_type) {
        case PY_STR:
            if (o.str_data != null && o.cap > 0) {
                mem::pool_free(o.str_data, o.cap);
            }
        case PY_TUPLE:
        case PY_LIST:
            if (o.items != null) {
                for (usz i = 0; i < o.len; i++) {
                    py_decref(o.items[i]);
                }
                mem::pool_free(o.items, o.cap * usz::size);
            }
        case PY_DICT:
            if (o.entries != null) {
                for (usz i = 0; i < o.cap; i++) {
                    if (o.entries[i].state == 1) {
                        py_decref(o.entries[i].key);
                        py_decref(o.entries[i].val);
                    }
                }
                mem::pool_free(o.entries, o.cap * DictEntry::size);
            }
        case PY_CELL:
            py_decref(o.ref_a);
        case PY_CODE:
            if (o.bytecode != null && o.code_len > 0) {
                mem::pool_free(o.bytecode, o.code_len * ushort::size);
            }
            if (o.items != null) {
                for (usz i = 0; i < o.len; i++) {
                    py_decref(o.items[i]);
                }
                mem::pool_free(o.items, o.cap * usz::size);
            }
            if (o.names != null) {
                for (usz i = 0; i < o.names_len; i++) {
                    py_decref(o.names[i]);
                }
                mem::pool_free(o.names, o.names_len * usz::size);
            }
        case PY_FUNC:
            py_decref(o.ref_a); // code
            py_decref(o.ref_b); // globals
            py_decref(o.ref_c); // closure tuple
        case PY_FRAME:
            for (usz i = 0; i < MAX_FRAME_LOCALS; i++) {
                py_decref(o.f_locals[i]);
            }
            for (usz i = 0; i < (usz)o.f_sp; i++) {
                py_decref(o.f_stack[i]);
            }
            py_decref(o.ref_a); // code
            py_decref(o.ref_b); // globals
            py_decref(o.ref_c); // back frame
        case PY_GEN:
            py_decref(o.ref_a); // suspended PyFrame
        case PY_ITER:
            py_decref(o.ref_a); // target list/tuple/dict
        default:
            break;
    }
    g_live_objs--;
    g_total_deallocs++;
    mem::pool_free(o, PyObj::size);
}

fn void py_decref(PyObj* o) {
    if (o == null || o.immortal) return;
    g_total_decrefs++;
    o.ob_refcnt--;
    if (o.ob_refcnt == 0) {
        py_dealloc(o);
    }
}

fn PyObj* py_int_new(long v) {
    PyObj* o = py_alloc(PY_INT);
    if (o == null) return null;
    o.int_val = v;
    return o;
}

fn PyObj* py_str_new(char* s, usz len) {
    PyObj* o = py_alloc(PY_STR);
    if (o == null) return null;
    usz cap = len > 0 ? len : 1;
    char* buf = (char*)mem::pool_alloc(cap);
    if (buf == null) { py_decref(o); return null; }
    if (len > 0) mem::memcpy(buf, s, len);
    o.str_data = buf;
    o.len = len;
    o.cap = cap;
    o.hash_val = mem::fnv1a_bytes(buf, len);
    return o;
}

fn PyObj* py_cell_new(PyObj* initial) {
    PyObj* o = py_alloc(PY_CELL);
    if (o == null) return null;
    o.ref_a = py_incref(initial);
    return o;
}

fn bool py_truthy(PyObj* o) {
    if (o == null) return false;
    switch (o.ob_type) {
        case PY_NONE: return false;
        case PY_BOOL:
        case PY_INT:  return o.int_val != 0;
        case PY_STR:
        case PY_TUPLE:
        case PY_LIST:
        case PY_DICT: return o.len != 0;
        default:      return true;
    }
}

fn ulong py_hash(PyObj* o) {
    if (o == null) return 0;
    switch (o.ob_type) {
        case PY_NONE: return 0x12345678;
        case PY_BOOL:
        case PY_INT:
            ulong u = (ulong)o.int_val;
            u ^= u >> 33;
            u *= 0xff51afd7ed558ccd;
            u ^= u >> 33;
            return u;
        case PY_STR:
            return o.hash_val;
        case PY_TUPLE:
            ulong h = 0x345678;
            for (usz i = 0; i < o.len; i++) {
                h = mem::mix64(h, py_hash(o.items[i]));
            }
            return h;
        default:
            return (ulong)(usz)o;
    }
}

fn bool py_equal(PyObj* a, PyObj* b) {
    if (a == b) return true;
    if (a == null || b == null) return false;
    if ((a.ob_type == PY_INT || a.ob_type == PY_BOOL) && (b.ob_type == PY_INT || b.ob_type == PY_BOOL)) {
        return a.int_val == b.int_val;
    }
    if (a.ob_type != b.ob_type) return false;
    switch (a.ob_type) {
        case PY_STR:
            return a.len == b.len && a.hash_val == b.hash_val && mem::bytes_eq(a.str_data, b.str_data, a.len);
        case PY_TUPLE:
        case PY_LIST:
            if (a.len != b.len) return false;
            for (usz i = 0; i < a.len; i++) {
                if (!py_equal(a.items[i], b.items[i])) return false;
            }
            return true;
        default:
            return false;
    }
}
