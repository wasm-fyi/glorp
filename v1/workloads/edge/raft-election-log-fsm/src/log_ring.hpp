#pragma once

#include "types.hpp"

namespace raft {

class LogRing {
public:
    LogRing()
        : slots_(nullptr),
          cap_(0),
          mask_(0),
          base_index_(0),
          base_term_(0),
          base_hash_(0),
          last_index_(0),
          last_term_(0) {}

    bool init(uint32_t capacity);
    void reset();

    inline uint32_t capacity() const { return cap_; }
    inline uint32_t base_index() const { return base_index_; }
    inline uint32_t base_term() const { return base_term_; }
    inline uint64_t base_hash() const { return base_hash_; }
    inline uint32_t last_index() const { return last_index_; }
    inline uint32_t last_term() const { return last_term_; }
    inline uint32_t size() const { return last_index_ - base_index_; }
    inline uint32_t free_slots() const { return cap_ - size(); }

    inline bool has_index(uint32_t idx) const {
        return idx > base_index_ && idx <= last_index_;
    }

    bool term_at(uint32_t idx, uint32_t& out_term) const;
    uint64_t hash_at(uint32_t idx) const;
    const LogEntry* entry_at(uint32_t idx) const;

    bool append(const LogEntry& entry);
    uint32_t truncate_from(uint32_t from_idx);
    bool compact_to(uint32_t snap_index, uint32_t snap_term, uint64_t snap_hash);
    bool install_snapshot(uint32_t snap_index, uint32_t snap_term, uint64_t snap_hash);

    uint32_t find_first_index_of_term(uint32_t term, uint32_t hint_idx) const;
    uint32_t find_last_index_of_term(uint32_t term) const;

private:
    LogEntry* slots_;
    uint32_t cap_;
    uint32_t mask_;
    uint32_t base_index_;
    uint32_t base_term_;
    uint64_t base_hash_;
    uint32_t last_index_;
    uint32_t last_term_;
};

}  // namespace raft
