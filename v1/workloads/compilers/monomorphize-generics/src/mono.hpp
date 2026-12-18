#pragma once
#include "types.hpp"
#include <stddef.h>
#include <stdint.h>

namespace mono {

constexpr size_t kMaxCallSites = 8;
constexpr size_t kMaxGenericFns = 48;
constexpr size_t kMaxMonoInstances = 1024;
constexpr size_t kMaxTypeDepth = 12;

struct CallSite {
    uint16_t callee_fn_id;
    uint8_t num_type_args;
    uint32_t type_args[kMaxTypeArgs];
};

struct GenericFn {
    uint16_t fn_id;
    uint8_t num_type_params;
    uint8_t num_calls;
    uint32_t ret_type;
    uint32_t param_type;
    CallSite calls[kMaxCallSites];
};

struct InstKey {
    uint16_t fn_id;
    uint8_t num_args;
    uint32_t args[kMaxTypeArgs];
    uint64_t mangled_hash;
};

struct MonoInstance {
    InstKey key;
    uint32_t concrete_ret_size;
    uint32_t concrete_param_size;
    uint8_t num_resolved_calls;
    uint32_t resolved_callees[kMaxCallSites];
    uint32_t parent_inst_id;
    uint32_t max_arg_depth;
};

enum class MonoStatus : uint8_t {
    OK = 0,
    POLYMORPHIC_RECURSION = 1,
    CAPACITY_EXCEEDED = 2,
};

struct MonoResult {
    MonoStatus status;
    uint32_t num_instances;
    uint32_t total_call_edges;
    uint64_t digest;
};

class MonoEngine {
public:
    void init(TypeArena *arena);
    uint16_t add_fn(const GenericFn &fn);
    MonoResult monomorphize_from(uint16_t entry_fn_id, const uint32_t *entry_args, uint8_t n_args);

    const MonoInstance *instances() const { return instances_; }

private:
    uint64_t hash_key(uint16_t fn_id, const uint32_t *args, uint8_t n_args) const;
    uint32_t find_or_insert(uint16_t fn_id, const uint32_t *args, uint8_t n_args, uint32_t parent_id, bool *is_new);
    bool check_polymorphic_recursion(uint32_t parent_id, uint16_t callee_fn, uint32_t new_max_depth) const;

    TypeArena *arena_ = nullptr;
    GenericFn *fns_ = nullptr;
    size_t num_fns_ = 0;

    MonoInstance *instances_ = nullptr;
    size_t num_instances_ = 0;
    uint32_t *inst_buckets_ = nullptr;
    uint32_t *worklist_ = nullptr;

    static constexpr size_t kInstBuckets = 2048;
};

}  // namespace mono
