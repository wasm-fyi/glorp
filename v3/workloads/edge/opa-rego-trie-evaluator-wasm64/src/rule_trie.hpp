#pragma once

#include "ast.hpp"

namespace rego {

struct InputPathKey {
    Slice<const Value *> segments; // ground string or int segments under `input`
    uint64_t hash64 = 0;

    bool equals(const InputPathKey &o) const;
};

struct TrieStats {
    uint64_t lookups = 0;
    uint64_t rules_total_possible = 0;
    uint64_t rules_dispatched = 0;
    uint64_t rules_pruned = 0;
    uint64_t nodes_visited = 0;
};

struct RuleTrieNode;

struct TrieEdge {
    const Value *match_val = nullptr;
    RuleTrieNode *child = nullptr;
};

struct RuleTrieNode {
    bool is_leaf = true;
    InputPathKey split_path;
    Slice<TrieEdge> edges;      // exact literal value branches
    RuleTrieNode *wildcard = nullptr; // rules unconstrained on split_path
    Slice<uint32_t> rule_ids;   // leaf candidate rule indices into PolicyModule::rules
};

class RuleTrie {
public:
    RuleTrie() = default;
    explicit RuleTrie(Arena *arena) : arena_(arena) {}

    void build(const PolicyModule &mod, StrView head_name);
    void lookup(const Value *input, Vec<uint32_t> &out_rules, TrieStats &stats) const;
    uint32_t total_rules() const { return total_rules_; }
    uint32_t node_count() const { return node_count_; }

private:
    struct Guard {
        InputPathKey path;
        const Value *val;
    };

    struct RuleInfo {
        uint32_t rule_id;
        Slice<Guard> guards;
    };

    Arena *arena_ = nullptr;
    RuleTrieNode *root_ = nullptr;
    uint32_t total_rules_ = 0;
    uint32_t node_count_ = 0;

    bool extract_input_path(const Term *t, InputPathKey &out_path);
    Slice<Guard> extract_guards(const Rule &rule);
    RuleTrieNode *build_node(Slice<RuleInfo> subset, Vec<InputPathKey> &used_paths, uint32_t depth);
    const Value *eval_input_path(const Value *input, const InputPathKey &path) const;
    void lookup_node(const RuleTrieNode *node, const Value *input, Vec<uint32_t> &out_rules, TrieStats &stats) const;
};

} // namespace rego
