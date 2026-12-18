module collections;
import mem;
import object;

// CPython-style PyTuple, PyList, PyDict (perturbation-probed open addressing), and PyIter.

fn PyObj* py_tuple_new(usz n) {
    PyObj* t = object::py_alloc(object::PY_TUPLE);
    if (t == null) return null;
    usz cap = n > 0 ? n : 1;
    PyObj** arr = (PyObj**)mem::pool_calloc(cap * usz::size);
    if (arr == null) { object::py_decref(t); return null; }
    t.items = arr;
    t.len = n;
    t.cap = cap;
    return t;
}

fn PyObj* py_list_new(usz init_cap) {
    PyObj* lst = object::py_alloc(object::PY_LIST);
    if (lst == null) return null;
    usz cap = init_cap >= 4 ? init_cap : 4;
    PyObj** arr = (PyObj**)mem::pool_calloc(cap * usz::size);
    if (arr == null) { object::py_decref(lst); return null; }
    lst.items = arr;
    lst.len = 0;
    lst.cap = cap;
    return lst;
}

fn bool py_list_append(PyObj* lst, PyObj* item) {
    if (lst.len >= lst.cap) {
        usz new_cap = lst.cap * 2;
        PyObj** nbuf = (PyObj**)mem::pool_calloc(new_cap * usz::size);
        if (nbuf == null) return false;
        mem::memcpy(nbuf, lst.items, lst.len * usz::size);
        mem::pool_free(lst.items, lst.cap * usz::size);
        lst.items = nbuf;
        lst.cap = new_cap;
    }
    lst.items[lst.len++] = object::py_incref(item);
    return true;
}

fn PyObj* py_list_pop(PyObj* lst) {
    if (lst.len == 0) return null;
    lst.len--;
    PyObj* item = lst.items[lst.len];
    lst.items[lst.len] = null;
    return item; // transfers ownership (caller owns ref)
}

fn bool py_list_index(PyObj* seq, long raw_idx, usz* out_idx) {
    long idx = raw_idx;
    if (idx < 0) idx += (long)seq.len;
    if (idx < 0 || idx >= (long)seq.len) return false;
    *out_idx = (usz)idx;
    return true;
}

// CPython open-addressing dict with perturbation probing:
//   j = hash & mask; perturb = hash;
//   loop: perturb >>= 5; j = (5*j + 1 + perturb) & mask;
ulong g_dict_resizes = 0;

fn PyObj* py_dict_new(usz init_cap) {
    PyObj* d = object::py_alloc(object::PY_DICT);
    if (d == null) return null;
    usz cap = 8;
    while (cap < init_cap) cap <<= 1;
    DictEntry* ents = (DictEntry*)mem::pool_calloc(cap * DictEntry::size);
    if (ents == null) { object::py_decref(d); return null; }
    d.entries = ents;
    d.cap = cap;
    d.len = 0;
    d.dict_used = 0;
    return d;
}

fn bool py_dict_resize(PyObj* d, usz new_cap) {
    DictEntry* old_ents = d.entries;
    usz old_cap = d.cap;
    DictEntry* new_ents = (DictEntry*)mem::pool_calloc(new_cap * DictEntry::size);
    if (new_ents == null) return false;

    usz mask = new_cap - 1;
    for (usz i = 0; i < old_cap; i++) {
        if (old_ents[i].state == 1) {
            ulong h = old_ents[i].hash;
            usz j = (usz)(h & (ulong)mask);
            ulong perturb = h;
            while (new_ents[j].state != 0) {
                perturb >>= 5;
                j = (usz)(((ulong)j * 5 + 1 + perturb) & (ulong)mask);
            }
            new_ents[j] = old_ents[i];
        }
    }
    mem::pool_free(old_ents, old_cap * DictEntry::size);
    d.entries = new_ents;
    d.cap = new_cap;
    d.dict_used = d.len;
    g_dict_resizes++;
    return true;
}

fn DictEntry* py_dict_lookup(PyObj* d, PyObj* key, ulong h, bool for_insert) {
    usz mask = d.cap - 1;
    usz j = (usz)(h & (ulong)mask);
    ulong perturb = h;
    DictEntry* first_dummy = null;

    for (;;) {
        DictEntry* ep = &d.entries[j];
        if (ep.state == 0) {
            return (for_insert && first_dummy != null) ? first_dummy : ep;
        }
        if (ep.state == 1) {
            if (ep.hash == h && object::py_equal(ep.key, key)) {
                return ep;
            }
        } else if (ep.state == 2 && first_dummy == null) {
            first_dummy = ep;
        }
        perturb >>= 5;
        j = (usz)(((ulong)j * 5 + 1 + perturb) & (ulong)mask);
    }
}

fn bool py_dict_set(PyObj* d, PyObj* key, PyObj* val) {
    if ((d.dict_used + 1) * 3 >= d.cap * 2) {
        usz next_cap = (d.len * 2 >= d.cap) ? d.cap * 2 : d.cap;
        if (next_cap < 8) next_cap = 8;
        if (!py_dict_resize(d, next_cap)) return false;
    }
    ulong h = object::py_hash(key);
    DictEntry* ep = py_dict_lookup(d, key, h, true);
    if (ep.state == 1) {
        PyObj* old_v = ep.val;
        ep.val = object::py_incref(val);
        object::py_decref(old_v);
        return true;
    }
    if (ep.state == 0) d.dict_used++;
    ep.state = 1;
    ep.hash = h;
    ep.key = object::py_incref(key);
    ep.val = object::py_incref(val);
    d.len++;
    return true;
}

// Returns borrowed reference (or null if missing)
fn PyObj* py_dict_get_borrowed(PyObj* d, PyObj* key) {
    ulong h = object::py_hash(key);
    DictEntry* ep = py_dict_lookup(d, key, h, false);
    if (ep.state == 1) return ep.val;
    return null;
}

fn bool py_dict_del(PyObj* d, PyObj* key) {
    ulong h = object::py_hash(key);
    DictEntry* ep = py_dict_lookup(d, key, h, false);
    if (ep.state != 1) return false;
    object::py_decref(ep.key);
    object::py_decref(ep.val);
    ep.key = null;
    ep.val = null;
    ep.state = 2; // dummy tombstone
    d.len--;
    return true;
}

fn PyObj* py_str_concat(PyObj* a, PyObj* b) {
    usz n = a.len + b.len;
    PyObj* out = object::py_alloc(object::PY_STR);
    if (out == null) return null;
    usz cap = n > 0 ? n : 1;
    char* buf = (char*)mem::pool_alloc(cap);
    if (buf == null) { object::py_decref(out); return null; }
    if (a.len > 0) mem::memcpy(buf, a.str_data, a.len);
    if (b.len > 0) mem::memcpy(&buf[a.len], b.str_data, b.len);
    out.str_data = buf;
    out.len = n;
    out.cap = cap;
    out.hash_val = mem::fnv1a_bytes(buf, n);
    return out;
}

fn PyObj* py_iter_range(long start, long stop, long step) {
    PyObj* it = object::py_alloc(object::PY_ITER);
    if (it == null) return null;
    it.iter_kind = object::ITER_RANGE;
    it.iter_cur = start;
    it.iter_stop = stop;
    it.iter_step = step;
    return it;
}

fn PyObj* py_iter_from(PyObj* obj) {
    if (obj.ob_type == object::PY_GEN || obj.ob_type == object::PY_ITER) {
        return object::py_incref(obj);
    }
    PyObj* it = object::py_alloc(object::PY_ITER);
    if (it == null) return null;
    it.ref_a = object::py_incref(obj);
    it.iter_cur = 0;
    switch (obj.ob_type) {
        case object::PY_LIST:  it.iter_kind = object::ITER_LIST;
        case object::PY_TUPLE: it.iter_kind = object::ITER_TUPLE;
        case object::PY_DICT:  it.iter_kind = object::ITER_DICT;
        default:
            object::py_decref(it);
            return null;
    }
    return it;
}

// Advances a non-generator PyIter; returns owned ref or null on StopIteration
fn PyObj* py_iter_next_native(PyObj* it) {
    switch (it.iter_kind) {
        case object::ITER_RANGE:
            if ((it.iter_step > 0 && it.iter_cur >= it.iter_stop) ||
                (it.iter_step < 0 && it.iter_cur <= it.iter_stop) || it.iter_step == 0) {
                return null;
            }
            long v = it.iter_cur;
            it.iter_cur += it.iter_step;
            return object::py_int_new(v);
        case object::ITER_LIST:
        case object::ITER_TUPLE:
            PyObj* seq = it.ref_a;
            if ((usz)it.iter_cur >= seq.len) return null;
            PyObj* item = seq.items[(usz)it.iter_cur];
            it.iter_cur++;
            return object::py_incref(item);
        case object::ITER_DICT:
            PyObj* d = it.ref_a;
            while ((usz)it.iter_cur < d.cap) {
                usz idx = (usz)it.iter_cur;
                it.iter_cur++;
                if (d.entries[idx].state == 1) {
                    return object::py_incref(d.entries[idx].key);
                }
            }
            return null;
        default:
            return null;
    }
}
