module remset;

import types;

const uint MAX_ROOTS    = 512;
const uint MAX_REMSET   = 2048;
const uint MAX_WORKLIST = 4096;

struct RootStack {
    uint count;
    types::ObjHeader**[MAX_ROOTS] slots;
}

struct RememberedSet {
    uint count;
    types::ObjHeader*[MAX_REMSET] parents;
}

struct MarkWorklist {
    uint count;
    types::ObjHeader*[MAX_WORKLIST] items;
}

fn void roots_reset(RootStack* rs) {
    rs.count = 0;
}

fn uint roots_mark(RootStack* rs) @inline {
    return rs.count;
}

fn void roots_restore(RootStack* rs, uint saved) @inline {
    rs.count = saved;
}

fn void roots_push(RootStack* rs, types::ObjHeader** slot) {
    if (rs.count < MAX_ROOTS) {
        rs.slots[rs.count++] = slot;
    }
}

fn void remset_clear(RememberedSet* rem) {
    for (uint i = 0; i < rem.count; i++) {
        rem.parents[i].flags &= (char)(~types::FLAG_IN_REMSET);
    }
    rem.count = 0;
}

fn void remset_add(RememberedSet* rem, types::ObjHeader* parent) {
    if ((parent.flags & types::FLAG_IN_REMSET) != 0) return;
    if (rem.count < MAX_REMSET) {
        parent.flags |= types::FLAG_IN_REMSET;
        rem.parents[rem.count++] = parent;
    }
}

fn void worklist_reset(MarkWorklist* wl) {
    wl.count = 0;
}

fn void worklist_push(MarkWorklist* wl, types::ObjHeader* obj) {
    if (wl.count < MAX_WORKLIST) {
        wl.items[wl.count++] = obj;
    }
}

fn types::ObjHeader* worklist_pop(MarkWorklist* wl) {
    if (wl.count == 0) return null;
    return wl.items[--wl.count];
}
