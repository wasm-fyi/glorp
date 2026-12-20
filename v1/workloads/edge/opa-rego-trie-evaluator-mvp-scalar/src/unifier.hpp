#pragma once

#include "ast.hpp"
#include "rule_trie.hpp"

namespace rego {

struct EvalStats {
    TrieStats trie;
    uint64_t unify_calls = 0;
    uint64_t backtracks = 0;
    uint64_t frame_pushes = 0;
    uint64_t builtin_calls = 0;
    uint64_t cache_hits = 0;
};

struct BindingFrame {
    const Value **slots = nullptr;
    uint16_t num_vars = 0;
    Vec<uint16_t> trail;

    uint32_t mark() const { return trail.size(); }

    bool bind(uint16_t var_id, const Value *v) {
        if (var_id >= num_vars || !v) return false;
        if (slots[var_id] != nullptr) {
            return value_equal(slots[var_id], v);
        }
        slots[var_id] = v;
        trail.push(var_id);
        return true;
    }

    void unwind(uint32_t m) {
        while (trail.size() > m) {
            uint16_t id = trail.back();
            trail.pop();
            slots[id] = nullptr;
        }
    }
};

struct RuleIndexEntry {
    StrView head_name;
    RuleKind kind;
    RuleTrie *trie;
    const Value *default_val;
};

struct MemoEntry {
    StrView head_name;
    const Value *val;
    bool defined;
};

struct VoidCb {
    void *ctx;
    void (*fn)(void *);
    void operator()() const { fn(ctx); }
};

struct ValCb {
    void *ctx;
    void (*fn)(void *, const Value *);
    void operator()(const Value *v) const { fn(ctx, v); }
};

template <typename F>
VoidCb make_void_cb(F &f) {
    return VoidCb{&f, [](void *p) { (*static_cast<F *>(p))(); }};
}

template <typename F>
ValCb make_val_cb(F &f) {
    return ValCb{&f, [](void *p, const Value *v) { (*static_cast<F *>(p))(v); }};
}

class UnifierVM {
public:
    UnifierVM(Arena &arena, const PolicyModule &mod, const Value *data_doc);

    void reset_for_input(const Value *input_doc);
    const Value *eval_virtual_doc(StrView head_name);
    const EvalStats &stats() const { return stats_; }
    uint32_t total_trie_nodes() const;

private:
    Arena &arena_;
    const PolicyModule &mod_;
    const Value *data_ = nullptr;
    const Value *input_ = nullptr;
    Vec<RuleIndexEntry> index_;
    Vec<MemoEntry> memo_;
    EvalStats stats_{};

    const RuleIndexEntry *find_index(StrView head) const;
    const Value *eval_ground_term(BindingFrame &frame, const Term *t);
    const Value *eval_builtin(StrView name, Slice<const Value *> args);

    void eval_term_all(BindingFrame &frame, const Term *t, ValCb cb);
    void eval_ref_step(BindingFrame &frame, const Term *ref, uint32_t idx, const Value *cur, ValCb cb);
    void unify_term_val(BindingFrame &frame, const Term *t, const Value *v, VoidCb cb);
    void eval_body(BindingFrame &frame, const Rule &rule, uint32_t stmt_idx, VoidCb on_sol);

    bool eval_stmt_check(BindingFrame &frame, const Stmt *st);
};

} // namespace rego
