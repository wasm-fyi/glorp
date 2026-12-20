#pragma once

#include "types.hpp"

namespace raft {

class KvFsm {
public:
    KvFsm();

    void reset();
    void apply(const LogEntry& entry);

    bool get(uint32_t key, int64_t& out_val, uint32_t& out_version) const;
    uint32_t live_count() const { return live_count_; }
    uint64_t applied_ops() const { return applied_ops_; }
    uint64_t cas_successes() const { return cas_successes_; }
    uint64_t cas_failures() const { return cas_failures_; }

    uint64_t state_digest() const;

    void serialize_snapshot(SnapshotData& out,
                            uint32_t last_included_index,
                            uint32_t last_included_term,
                            uint64_t last_included_hash) const;

    bool restore_snapshot(const SnapshotData& snap);

    static uint64_t compute_snapshot_digest(const KvSnapEntry* sorted_entries,
                                            uint32_t count,
                                            uint64_t applied_ops,
                                            uint64_t cas_successes,
                                            uint64_t cas_failures);

private:
    enum SlotState : uint8_t {
        SLOT_EMPTY = 0,
        SLOT_OCCUPIED = 1,
        SLOT_TOMBSTONE = 2,
    };

    struct Slot {
        uint32_t key;
        uint32_t version;
        int64_t value;
        uint8_t state;
        uint8_t pad[7];
    };

    static inline uint32_t hash_key(uint32_t key) {
        uint32_t h = key ^ 0x9E3779B9u;
        h ^= h >> 16;
        h *= 0x85EBCA6Bu;
        h ^= h >> 13;
        h *= 0xC2B2AE35u;
        h ^= h >> 16;
        return h;
    }

    int32_t find_slot(uint32_t key) const;
    void put_internal(uint32_t key, int64_t value, uint32_t version, bool force_version);
    void erase_internal(uint32_t key);
    void rehash_in_place();
    uint32_t collect_sorted(KvSnapEntry* out) const;

    Slot table_[KV_CAPACITY];
    uint32_t live_count_;
    uint32_t tombstones_;
    uint64_t applied_ops_;
    uint64_t cas_successes_;
    uint64_t cas_failures_;
};

}  // namespace raft
