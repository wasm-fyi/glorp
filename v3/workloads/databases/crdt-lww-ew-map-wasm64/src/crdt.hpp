#ifndef CRDT_HPP
#define CRDT_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "glorp_shim.h"

static constexpr uint32_t MAX_REPLICAS = 8u;
static constexpr uint32_t MAX_CLOUD    = 256u;
static constexpr uint32_t MAX_DOT_ENTS = 1024u;

struct Dot {
    uint8_t  replica;
    uint32_t seq;

    bool operator==(const Dot &o) const {
        return replica == o.replica && seq == o.seq;
    }
    bool operator<(const Dot &o) const {
        if (replica != o.replica) return replica < o.replica;
        return seq < o.seq;
    }
};

struct CausalContext {
    alignas(16) uint32_t vv[MAX_REPLICAS];
    Dot      cloud[MAX_CLOUD];
    uint32_t cloud_len;

    void reset();
    bool contains(Dot d) const;
    Dot  next_dot(uint8_t replica);
    void insert_dot(Dot d);
    void compact();
    void join(const CausalContext &other);
    bool equals(const CausalContext &other) const;
};

enum EntryKind : uint8_t {
    KIND_LWW_REG = 1,
    KIND_OR_SET  = 2,
    KIND_EW_FLAG = 3,
};

struct DotEntry {
    uint32_t  key;
    uint32_t  elem_id;  /* element ID for OR-Set; 0 for LWW/EW */
    Dot       dot;
    uint64_t  value;    /* value for LWW; 1 for active EWFlag/ORSet */
    uint64_t  ts;       /* logical HLC/Lamport timestamp for LWW tie-break */
    EntryKind kind;
};

struct CRDTMap {
    uint8_t       replica_id;
    CausalContext ctx;
    DotEntry      entries[MAX_DOT_ENTS];
    uint32_t      entry_count;

    void init(uint8_t rid);

    /* Mutators that return delta state for anti-entropy gossip */
    void lww_put(uint32_t key, uint64_t value, uint64_t ts, CRDTMap &delta_out);
    void lww_remove(uint32_t key, CRDTMap &delta_out);

    void orset_add(uint32_t key, uint32_t elem_id, CRDTMap &delta_out);
    void orset_remove(uint32_t key, uint32_t elem_id, CRDTMap &delta_out);

    void ew_enable(uint32_t key, CRDTMap &delta_out);
    void ew_disable(uint32_t key, CRDTMap &delta_out);

    /* Lattice join: this = this ⊔ other */
    void join(const CRDTMap &other);

    /* Queries */
    bool lww_get(uint32_t key, uint64_t &val_out) const;
    bool orset_contains(uint32_t key, uint32_t elem_id) const;
    uint32_t orset_size(uint32_t key) const;
    bool ew_read(uint32_t key) const;

    /* Canonical state hash independent of internal entry ordering */
    uint64_t canonical_digest() const;
};

#endif
