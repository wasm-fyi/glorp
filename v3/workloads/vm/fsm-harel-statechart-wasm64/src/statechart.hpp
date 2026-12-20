#pragma once
#include <stdint.h>
#include <stddef.h>

namespace harel {

static constexpr uint32_t MAX_STATES = 64;
static constexpr uint32_t MAX_CHILDREN = 12;
static constexpr uint32_t MAX_TRANS = 128;
static constexpr uint32_t MAX_EVENTS = 64;
static constexpr uint32_t MAX_VARS = 16;

enum StateKind : uint8_t {
    SK_COMPOSITE = 0,
    SK_PARALLEL  = 1,
    SK_BASIC     = 2,
    SK_FINAL     = 3
};

enum TransKind : uint8_t {
    TK_EXTERNAL = 0,
    TK_INTERNAL = 1,
    TK_LOCAL    = 2
};

enum HistoryKind : uint8_t {
    HK_NONE    = 0,
    HK_SHALLOW = 1,
    HK_DEEP    = 2
};

struct StateNode {
    int16_t id;
    int16_t parent;
    uint8_t depth;
    StateKind kind;
    int16_t initial_child;
    int16_t last_child;
    int16_t children[MAX_CHILDREN];
    uint8_t num_children;
    uint16_t entry_act;
    uint16_t exit_act;
};

struct Transition {
    int16_t src;
    int16_t dst;
    int16_t event_id; // < 0 means completion / anonymous transition
    uint16_t guard_id;
    uint16_t action_id;
    TransKind kind;
    HistoryKind history;
};

struct Event {
    int16_t id;
    int32_t param;
};

class StatechartVM;
using GuardFn = bool (*)(const StatechartVM& vm, uint16_t guard_id, const Event& ev);
using ActionFn = void (*)(StatechartVM& vm, uint16_t action_id, const Event& ev);

class StatechartVM {
public:
    StateNode nodes[MAX_STATES];
    uint32_t num_nodes;
    bool active[MAX_STATES];

    Transition trans[MAX_TRANS];
    uint32_t num_trans;

    Event evq[MAX_EVENTS];
    uint32_t eq_head;
    uint32_t eq_tail;
    uint32_t eq_count;

    int32_t vars[MAX_VARS];
    uint64_t trace_hash;
    uint32_t microsteps;
    uint32_t transitions_fired;

    GuardFn guard_cb;
    ActionFn action_cb;

    void reset(GuardFn gf, ActionFn af);
    int16_t add_state(int16_t parent, StateKind kind, uint16_t entry_act = 0, uint16_t exit_act = 0);
    void set_initial(int16_t composite, int16_t child);
    void add_transition(int16_t src, int16_t dst, int16_t event_id,
                        uint16_t guard_id = 0, uint16_t action_id = 0,
                        TransKind kind = TK_EXTERNAL, HistoryKind hist = HK_NONE);

    void start();
    void enqueue_event(int16_t id, int32_t param = 0);
    void process_all(uint32_t max_steps = 2000);

    bool is_active(int16_t s) const { return s >= 0 && static_cast<uint32_t>(s) < num_nodes && active[s]; }
    bool check_invariants() const;
    uint64_t hash_state(uint64_t seed) const;

private:
    bool is_descendant(int16_t node, int16_t anc) const;
    int16_t find_lca(int16_t s, int16_t t, TransKind kind) const;
    void run_action(uint16_t act_id, const Event& ev);
    void enter_recursive(int16_t s, HistoryKind hk, const Event& ev);
    void fire_transition(const Transition& t, const Event& ev);
    void step_event(const Event& ev);
};

} // namespace harel
