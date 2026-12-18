#include "mono.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace mono {

void MonoEngine::init(TypeArena *arena) {
    arena_ = arena;
    fns_ = static_cast<GenericFn *>(glorp_calloc(kMaxGenericFns, sizeof(GenericFn)));
    instances_ = static_cast<MonoInstance *>(glorp_calloc(kMaxMonoInstances, sizeof(MonoInstance)));
    inst_buckets_ = static_cast<uint32_t *>(glorp_malloc(kInstBuckets * sizeof(uint32_t)));
    worklist_ = static_cast<uint32_t *>(glorp_malloc(kMaxMonoInstances * sizeof(uint32_t)));
    for (size_t i = 0; i < kInstBuckets; ++i) {
        inst_buckets_[i] = UINT32_MAX;
    }
    num_fns_ = 0;
    num_instances_ = 0;
}

uint16_t MonoEngine::add_fn(const GenericFn &fn) {
    if (num_fns_ >= kMaxGenericFns) return 0;
    uint16_t id = static_cast<uint16_t>(num_fns_);
    fns_[id] = fn;
    fns_[id].fn_id = id;
    num_fns_++;
    return id;
}

uint64_t MonoEngine::hash_key(uint16_t fn_id, const uint32_t *args, uint8_t n_args) const {
    uint64_t buf[2 + kMaxTypeArgs];
    buf[0] = (static_cast<uint64_t>(fn_id) << 16) | static_cast<uint64_t>(n_args);
    for (uint8_t i = 0; i < n_args; ++i) {
        buf[1 + i] = arena_->hash(args[i]);
    }
    return XXH64(buf, (1 + n_args) * sizeof(uint64_t), 0x517cc1b727220a95ULL);
}

static bool key_matches(const InstKey &k, uint16_t fn_id, const uint32_t *args, uint8_t n_args) {
    if (k.fn_id != fn_id || k.num_args != n_args) return false;
    for (uint8_t i = 0; i < n_args; ++i) {
        if (k.args[i] != args[i]) return false;
    }
    return true;
}

uint32_t MonoEngine::find_or_insert(
    uint16_t fn_id, const uint32_t *args, uint8_t n_args, uint32_t parent_id, bool *is_new
) {
    uint64_t h = hash_key(fn_id, args, n_args);
    size_t mask = kInstBuckets - 1;
    size_t slot = static_cast<size_t>(h) & mask;
    for (size_t probe = 0; probe < kInstBuckets; ++probe) {
        size_t idx = (slot + probe) & mask;
        uint32_t existing = inst_buckets_[idx];
        if (existing == UINT32_MAX) {
            if (num_instances_ >= kMaxMonoInstances) {
                *is_new = false;
                return UINT32_MAX;
            }
            uint32_t id = static_cast<uint32_t>(num_instances_++);
            MonoInstance &inst = instances_[id];
            inst.key.fn_id = fn_id;
            inst.key.num_args = n_args;
            uint32_t max_d = 0;
            for (uint8_t i = 0; i < n_args; ++i) {
                inst.key.args[i] = args[i];
                uint32_t d = arena_->depth(args[i]);
                if (d > max_d) max_d = d;
            }
            inst.key.mangled_hash = h;
            inst.parent_inst_id = parent_id;
            inst.max_arg_depth = max_d;
            inst.num_resolved_calls = 0;

            const GenericFn &fn = fns_[fn_id];
            uint32_t conc_ret = arena_->substitute(fn.ret_type, args, n_args);
            uint32_t conc_param = arena_->substitute(fn.param_type, args, n_args);
            inst.concrete_ret_size = arena_->compute_layout(conc_ret).size;
            inst.concrete_param_size = arena_->compute_layout(conc_param).size;

            inst_buckets_[idx] = id;
            *is_new = true;
            return id;
        }
        if (instances_[existing].key.mangled_hash == h &&
            key_matches(instances_[existing].key, fn_id, args, n_args)) {
            *is_new = false;
            return existing;
        }
    }
    *is_new = false;
    return UINT32_MAX;
}

bool MonoEngine::check_polymorphic_recursion(
    uint32_t parent_id, uint16_t callee_fn, uint32_t new_max_depth
) const {
    if (new_max_depth > kMaxTypeDepth) return true;
    uint32_t cur = parent_id;
    uint32_t steps = 0;
    while (cur != UINT32_MAX && steps < 64) {
        const MonoInstance &anc = instances_[cur];
        if (anc.key.fn_id == callee_fn && new_max_depth > anc.max_arg_depth) {
            return true;
        }
        cur = anc.parent_inst_id;
        steps++;
    }
    return false;
}

MonoResult MonoEngine::monomorphize_from(
    uint16_t entry_fn_id, const uint32_t *entry_args, uint8_t n_args
) {
    MonoResult res{MonoStatus::OK, 0, 0, 0};

    // Reset specialization table for this root collection
    for (size_t i = 0; i < kInstBuckets; ++i) inst_buckets_[i] = UINT32_MAX;
    num_instances_ = 0;

    bool is_new = false;
    uint32_t root_id = find_or_insert(entry_fn_id, entry_args, n_args, UINT32_MAX, &is_new);
    if (root_id == UINT32_MAX) {
        res.status = MonoStatus::CAPACITY_EXCEEDED;
        return res;
    }

    size_t head = 0;
    size_t tail = 0;
    worklist_[tail++] = root_id;

    while (head < tail) {
        uint32_t inst_id = worklist_[head++];
        const InstKey cur_key = instances_[inst_id].key;
        const GenericFn &fn = fns_[cur_key.fn_id];

        for (uint8_t c = 0; c < fn.num_calls; ++c) {
            const CallSite &cs = fn.calls[c];
            uint32_t sub_args[kMaxTypeArgs]{};
            uint32_t max_d = 0;
            for (uint8_t a = 0; a < cs.num_type_args; ++a) {
                sub_args[a] = arena_->substitute(cs.type_args[a], cur_key.args, cur_key.num_args);
                uint32_t d = arena_->depth(sub_args[a]);
                if (d > max_d) max_d = d;
            }

            if (check_polymorphic_recursion(inst_id, cs.callee_fn_id, max_d)) {
                res.status = MonoStatus::POLYMORPHIC_RECURSION;
                return res;
            }

            bool child_new = false;
            uint32_t child_id = find_or_insert(
                cs.callee_fn_id, sub_args, cs.num_type_args, inst_id, &child_new
            );
            if (child_id == UINT32_MAX) {
                res.status = MonoStatus::CAPACITY_EXCEEDED;
                return res;
            }

            instances_[inst_id].resolved_callees[instances_[inst_id].num_resolved_calls++] = child_id;
            res.total_call_edges++;

            if (child_new) {
                if (tail >= kMaxMonoInstances) {
                    res.status = MonoStatus::CAPACITY_EXCEEDED;
                    return res;
                }
                worklist_[tail++] = child_id;
            }
        }
    }

    res.num_instances = static_cast<uint32_t>(num_instances_);
    uint64_t digest = 14695981039346656037ULL;
    for (size_t i = 0; i < num_instances_; ++i) {
        const MonoInstance &inst = instances_[i];
        digest = XXH64(&inst.key.mangled_hash, sizeof(uint64_t), digest);
        uint64_t sizes = (static_cast<uint64_t>(inst.concrete_ret_size) << 32) |
                         static_cast<uint64_t>(inst.concrete_param_size);
        digest ^= sizes;
        digest *= 1099511628211ULL;
    }
    res.digest = digest;
    return res;
}

}  // namespace mono
