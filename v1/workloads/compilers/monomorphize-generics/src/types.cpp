#include "types.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace mono {

void TypeArena::init() {
    nodes_ = static_cast<TypeNode *>(glorp_calloc(kMaxTypes, sizeof(TypeNode)));
    structs_ = static_cast<StructDef *>(glorp_calloc(kMaxStructDefs, sizeof(StructDef)));
    hash_buckets_ = static_cast<uint32_t *>(glorp_malloc(kHashBuckets * sizeof(uint32_t)));
    for (size_t i = 0; i < kHashBuckets; ++i) {
        hash_buckets_[i] = UINT32_MAX;
    }
    num_nodes_ = 0;
    num_structs_ = 0;
}

static bool nodes_equal(const TypeNode &a, const TypeNode &b) {
    if (a.kind != b.kind || a.prim != b.prim || a.def_id != b.def_id || a.num_args != b.num_args) {
        return false;
    }
    for (uint8_t i = 0; i < a.num_args; ++i) {
        if (a.args[i] != b.args[i]) return false;
    }
    return true;
}

uint32_t TypeArena::intern(const TypeNode &cand_in) {
    TypeNode cand = cand_in;
    // Canonical structural hash using XXH64
    uint64_t buf[2 + kMaxTypeArgs];
    buf[0] = (static_cast<uint64_t>(cand.kind) << 32) |
             (static_cast<uint64_t>(cand.prim) << 24) |
             (static_cast<uint64_t>(cand.num_args) << 16) |
             static_cast<uint64_t>(cand.def_id);
    for (uint8_t i = 0; i < cand.num_args; ++i) {
        buf[1 + i] = nodes_[cand.args[i]].hash;
    }
    cand.hash = XXH64(buf, (1 + cand.num_args) * sizeof(uint64_t), 0x9e3779b97f4a7c15ULL);

    uint32_t max_child_depth = 0;
    for (uint8_t i = 0; i < cand.num_args; ++i) {
        uint32_t d = nodes_[cand.args[i]].depth;
        if (d > max_child_depth) max_child_depth = d;
    }
    cand.depth = (cand.num_args > 0) ? (max_child_depth + 1) : 1;

    size_t mask = kHashBuckets - 1;
    size_t slot = static_cast<size_t>(cand.hash) & mask;
    for (size_t probe = 0; probe < kHashBuckets; ++probe) {
        size_t idx = (slot + probe) & mask;
        uint32_t existing = hash_buckets_[idx];
        if (existing == UINT32_MAX) {
            if (num_nodes_ >= kMaxTypes) return 0;
            uint32_t id = static_cast<uint32_t>(num_nodes_++);
            nodes_[id] = cand;
            hash_buckets_[idx] = id;
            return id;
        }
        if (nodes_[existing].hash == cand.hash && nodes_equal(nodes_[existing], cand)) {
            return existing;
        }
    }
    return 0;
}

uint32_t TypeArena::prim(PrimKind p) {
    TypeNode n{};
    n.kind = TypeKind::PRIM;
    n.prim = p;
    return intern(n);
}

uint32_t TypeArena::var(uint16_t idx) {
    TypeNode n{};
    n.kind = TypeKind::VAR;
    n.def_id = idx;
    return intern(n);
}

uint32_t TypeArena::mk_struct(uint16_t def_id, const uint32_t *args, uint8_t n_args) {
    TypeNode n{};
    n.kind = TypeKind::STRUCT;
    n.def_id = def_id;
    n.num_args = (n_args > kMaxTypeArgs) ? kMaxTypeArgs : n_args;
    for (uint8_t i = 0; i < n.num_args; ++i) n.args[i] = args[i];
    return intern(n);
}

uint32_t TypeArena::mk_tuple(const uint32_t *elems, uint8_t n_elems) {
    TypeNode n{};
    n.kind = TypeKind::TUPLE;
    n.num_args = (n_elems > kMaxTypeArgs) ? kMaxTypeArgs : n_elems;
    for (uint8_t i = 0; i < n.num_args; ++i) n.args[i] = elems[i];
    return intern(n);
}

uint32_t TypeArena::mk_array(uint32_t elem_type, uint16_t len) {
    TypeNode n{};
    n.kind = TypeKind::ARRAY;
    n.def_id = len;
    n.num_args = 1;
    n.args[0] = elem_type;
    return intern(n);
}

uint32_t TypeArena::substitute(uint32_t tid, const uint32_t *env_args, uint8_t env_len) {
    const TypeNode &n = nodes_[tid];
    switch (n.kind) {
        case TypeKind::PRIM:
            return tid;
        case TypeKind::VAR:
            if (n.def_id < env_len) return env_args[n.def_id];
            return tid;
        case TypeKind::STRUCT: {
            uint32_t sub_args[kMaxTypeArgs]{};
            for (uint8_t i = 0; i < n.num_args; ++i) {
                sub_args[i] = substitute(n.args[i], env_args, env_len);
            }
            return mk_struct(n.def_id, sub_args, n.num_args);
        }
        case TypeKind::TUPLE: {
            uint32_t sub_elems[kMaxTypeArgs]{};
            for (uint8_t i = 0; i < n.num_args; ++i) {
                sub_elems[i] = substitute(n.args[i], env_args, env_len);
            }
            return mk_tuple(sub_elems, n.num_args);
        }
        case TypeKind::ARRAY: {
            uint32_t sub_elem = substitute(n.args[0], env_args, env_len);
            return mk_array(sub_elem, n.def_id);
        }
    }
    return tid;
}

bool TypeArena::is_concrete(uint32_t tid) const {
    const TypeNode &n = nodes_[tid];
    if (n.kind == TypeKind::VAR) return false;
    for (uint8_t i = 0; i < n.num_args; ++i) {
        if (!is_concrete(n.args[i])) return false;
    }
    return true;
}

uint32_t TypeArena::depth(uint32_t tid) const { return nodes_[tid].depth; }
uint64_t TypeArena::hash(uint32_t tid) const { return nodes_[tid].hash; }

uint16_t TypeArena::add_struct_def(const StructDef &def) {
    if (num_structs_ >= kMaxStructDefs) return 0;
    uint16_t id = static_cast<uint16_t>(num_structs_++);
    structs_[id] = def;
    return id;
}

static uint32_t align_up(uint32_t val, uint32_t align) {
    if (align <= 1) return val;
    return (val + align - 1) & ~(align - 1);
}

TypeLayout TypeArena::compute_layout(uint32_t tid, uint32_t recursion_guard) const {
    TypeLayout lay{};
    lay.size = 0;
    lay.align = 1;
    if (recursion_guard > 16) return lay;

    const TypeNode &n = nodes_[tid];
    switch (n.kind) {
        case TypeKind::PRIM:
            switch (n.prim) {
                case PrimKind::UNIT: lay.size = 0; lay.align = 1; break;
                case PrimKind::BOOL: lay.size = 1; lay.align = 1; break;
                case PrimKind::I32:
                case PrimKind::F32:
                case PrimKind::PTR:  lay.size = 4; lay.align = 4; break;
                case PrimKind::I64:
                case PrimKind::F64:  lay.size = 8; lay.align = 8; break;
            }
            return lay;
        case TypeKind::VAR:
            lay.size = 4;
            lay.align = 4;
            return lay;
        case TypeKind::ARRAY: {
            TypeLayout el = compute_layout(n.args[0], recursion_guard + 1);
            lay.align = el.align;
            lay.size = align_up(el.size, el.align) * static_cast<uint32_t>(n.def_id);
            return lay;
        }
        case TypeKind::TUPLE: {
            uint32_t off = 0;
            uint32_t max_a = 1;
            for (uint8_t i = 0; i < n.num_args; ++i) {
                TypeLayout fl = compute_layout(n.args[i], recursion_guard + 1);
                if (fl.align > max_a) max_a = fl.align;
                off = align_up(off, fl.align);
                lay.field_offsets[i] = off;
                off += fl.size;
            }
            lay.align = max_a;
            lay.size = align_up(off, max_a);
            return lay;
        }
        case TypeKind::STRUCT: {
            if (n.def_id >= num_structs_) return lay;
            const StructDef &sd = structs_[n.def_id];
            uint32_t off = 0;
            uint32_t max_a = 1;
            // Substitute type args on the fly for layout sizing
            TypeArena *mut_this = const_cast<TypeArena *>(this);
            for (uint8_t i = 0; i < sd.num_fields; ++i) {
                uint32_t ft = mut_this->substitute(sd.field_types[i], n.args, n.num_args);
                TypeLayout fl = compute_layout(ft, recursion_guard + 1);
                if (fl.align > max_a) max_a = fl.align;
                off = align_up(off, fl.align);
                lay.field_offsets[i] = off;
                off += fl.size;
            }
            lay.align = max_a;
            lay.size = align_up(off, max_a);
            return lay;
        }
    }
    return lay;
}

}  // namespace mono
