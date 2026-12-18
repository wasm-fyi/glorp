#pragma once
#include <stddef.h>
#include <stdint.h>

namespace mono {

constexpr size_t kMaxTypeArgs = 4;
constexpr size_t kMaxStructFields = 6;
constexpr size_t kMaxTypes = 2048;
constexpr size_t kMaxStructDefs = 32;

enum class PrimKind : uint8_t {
    UNIT = 0,
    BOOL = 1,
    I32 = 2,
    I64 = 3,
    F32 = 4,
    F64 = 5,
    PTR = 6,
};

enum class TypeKind : uint8_t {
    PRIM = 0,
    VAR = 1,
    STRUCT = 2,
    TUPLE = 3,
    ARRAY = 4,
};

struct TypeNode {
    TypeKind kind;
    PrimKind prim;
    uint16_t def_id;   // struct def id or var index or array len
    uint8_t num_args;
    uint32_t args[kMaxTypeArgs];
    uint32_t depth;
    uint64_t hash;
};

struct StructDef {
    uint64_t name_tag;
    uint8_t num_type_params;
    uint8_t num_fields;
    uint32_t field_types[kMaxStructFields];
};

struct TypeLayout {
    uint32_t size;
    uint32_t align;
    uint32_t field_offsets[kMaxStructFields];
};

class TypeArena {
public:
    void init();

    uint32_t prim(PrimKind p);
    uint32_t var(uint16_t idx);
    uint32_t mk_struct(uint16_t def_id, const uint32_t *args, uint8_t n_args);
    uint32_t mk_tuple(const uint32_t *elems, uint8_t n_elems);
    uint32_t mk_array(uint32_t elem_type, uint16_t len);

    uint32_t substitute(uint32_t tid, const uint32_t *env_args, uint8_t env_len);
    bool is_concrete(uint32_t tid) const;
    uint32_t depth(uint32_t tid) const;
    uint64_t hash(uint32_t tid) const;

    uint16_t add_struct_def(const StructDef &def);
    TypeLayout compute_layout(uint32_t tid, uint32_t recursion_guard = 0) const;

    const TypeNode &node(uint32_t tid) const { return nodes_[tid]; }
    size_t count() const { return num_nodes_; }

private:
    uint32_t intern(const TypeNode &cand);

    TypeNode *nodes_ = nullptr;
    size_t num_nodes_ = 0;
    StructDef *structs_ = nullptr;
    size_t num_structs_ = 0;
    uint32_t *hash_buckets_ = nullptr;
    static constexpr size_t kHashBuckets = 4096;
};

}  // namespace mono
