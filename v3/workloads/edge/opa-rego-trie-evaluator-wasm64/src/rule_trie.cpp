#include "rule_trie.hpp"
#include "xxhash.h"

namespace rego {

bool InputPathKey::equals(const InputPathKey &o) const {
    if (hash64 != o.hash64 || segments.len != o.segments.len) return false;
    for (uint32_t i = 0; i < segments.len; ++i) {
        if (!value_equal(segments[i], o.segments[i])) return false;
    }
    return true;
}

bool RuleTrie::extract_input_path(const Term *t, InputPathKey &out_path) {
    if (!t || t->kind != TermKind::Ref || !t->ref_base) return false;
    if (t->ref_base->kind != TermKind::Var || !t->ref_base->name.equals_cstr("input")) return false;
    if (t->ref_path.empty()) return false;
    const Value **segs = arena_->alloc<const Value *>(t->ref_path.len);
    uint64_t *hashes = arena_->alloc<uint64_t>(t->ref_path.len);
    for (uint32_t i = 0; i < t->ref_path.len; ++i) {
        if (t->ref_path[i]->kind != TermKind::Lit || !t->ref_path[i]->lit) return false;
        segs[i] = t->ref_path[i]->lit;
        hashes[i] = segs[i]->hash64;
    }
    out_path.segments = Slice<const Value *>{segs, t->ref_path.len};
    out_path.hash64 = XXH64(hashes, sizeof(uint64_t) * t->ref_path.len, 0x50415448ULL);
    return true;
}

Slice<RuleTrie::Guard> RuleTrie::extract_guards(const Rule &rule) {
    Vec<Guard> guards;
    for (uint32_t i = 0; i < rule.body.len; ++i) {
        const Stmt *st = rule.body[i];
        if (!st) continue;
        bool is_eq = (st->kind == StmtKind::Compare && st->cmp_op == CmpOp::Eq) ||
                     (st->kind == StmtKind::Unify);
        if (!is_eq) continue;
        InputPathKey pk{};
        if (extract_input_path(st->lhs, pk) && st->rhs && st->rhs->kind == TermKind::Lit && st->rhs->lit) {
            guards.push(Guard{pk, st->rhs->lit});
        } else if (extract_input_path(st->rhs, pk) && st->lhs && st->lhs->kind == TermKind::Lit && st->lhs->lit) {
            guards.push(Guard{pk, st->lhs->lit});
        }
    }
    return guards.freeze();
}

RuleTrieNode *RuleTrie::build_node(Slice<RuleInfo> subset, Vec<InputPathKey> &used_paths, uint32_t depth) {
    RuleTrieNode *node = arena_->alloc<RuleTrieNode>(1);
    node_count_++;

    if (subset.len <= 1 || depth >= 6) {
        node->is_leaf = true;
        uint32_t *ids = arena_->alloc<uint32_t>(subset.len);
        for (uint32_t i = 0; i < subset.len; ++i) ids[i] = subset[i].rule_id;
        node->rule_ids = Slice<uint32_t>{ids, subset.len};
        return node;
    }

    // Collect distinct candidate paths not yet used
    Vec<InputPathKey> candidates;
    for (uint32_t i = 0; i < subset.len; ++i) {
        for (uint32_t g = 0; g < subset[i].guards.len; ++g) {
            const InputPathKey &p = subset[i].guards[g].path;
            bool used = false;
            for (uint32_t u = 0; u < used_paths.size(); ++u) {
                if (used_paths[u].equals(p)) { used = true; break; }
            }
            if (used) continue;
            bool dup = false;
            for (uint32_t c = 0; c < candidates.size(); ++c) {
                if (candidates[c].equals(p)) { dup = true; break; }
            }
            if (!dup) candidates.push(p);
        }
    }

    if (candidates.empty()) {
        node->is_leaf = true;
        uint32_t *ids = arena_->alloc<uint32_t>(subset.len);
        for (uint32_t i = 0; i < subset.len; ++i) ids[i] = subset[i].rule_id;
        node->rule_ids = Slice<uint32_t>{ids, subset.len};
        return node;
    }

    // Score each candidate path by (# of rules constrained * 4 + # of distinct values * 3)
    uint32_t best_idx = 0;
    uint32_t best_score = 0;
    for (uint32_t c = 0; c < candidates.size(); ++c) {
        uint32_t covered = 0;
        Vec<const Value *> distinct;
        for (uint32_t i = 0; i < subset.len; ++i) {
            for (uint32_t g = 0; g < subset[i].guards.len; ++g) {
                if (subset[i].guards[g].path.equals(candidates[c])) {
                    covered++;
                    const Value *v = subset[i].guards[g].val;
                    bool seen = false;
                    for (uint32_t d = 0; d < distinct.size(); ++d) {
                        if (value_equal(distinct[d], v)) { seen = true; break; }
                    }
                    if (!seen) distinct.push(v);
                    break;
                }
            }
        }
        uint32_t score = covered * 4 + distinct.size() * 3;
        if (score > best_score) {
            best_score = score;
            best_idx = c;
        }
    }

    InputPathKey split = candidates[best_idx];
    node->is_leaf = false;
    node->split_path = split;

    Vec<const Value *> branch_vals;
    Vec<RuleInfo> wild_rules;
    for (uint32_t i = 0; i < subset.len; ++i) {
        const Value *matched = nullptr;
        for (uint32_t g = 0; g < subset[i].guards.len; ++g) {
            if (subset[i].guards[g].path.equals(split)) {
                matched = subset[i].guards[g].val;
                break;
            }
        }
        if (!matched) {
            wild_rules.push(subset[i]);
        } else {
            bool seen = false;
            for (uint32_t b = 0; b < branch_vals.size(); ++b) {
                if (value_equal(branch_vals[b], matched)) { seen = true; break; }
            }
            if (!seen) branch_vals.push(matched);
        }
    }

    used_paths.push(split);

    TrieEdge *edges = branch_vals.empty() ? nullptr : arena_->alloc<TrieEdge>(branch_vals.size());
    for (uint32_t b = 0; b < branch_vals.size(); ++b) {
        Vec<RuleInfo> sub;
        for (uint32_t i = 0; i < subset.len; ++i) {
            for (uint32_t g = 0; g < subset[i].guards.len; ++g) {
                if (subset[i].guards[g].path.equals(split) &&
                    value_equal(subset[i].guards[g].val, branch_vals[b])) {
                    sub.push(subset[i]);
                    break;
                }
            }
        }
        edges[b].match_val = branch_vals[b];
        edges[b].child = build_node(sub.freeze(), used_paths, depth + 1);
    }
    node->edges = Slice<TrieEdge>{edges, branch_vals.size()};

    if (!wild_rules.empty()) {
        node->wildcard = build_node(wild_rules.freeze(), used_paths, depth + 1);
    }

    used_paths.pop();
    return node;
}

void RuleTrie::build(const PolicyModule &mod, StrView head_name) {
    Vec<RuleInfo> infos;
    for (uint32_t i = 0; i < mod.rules.len; ++i) {
        if (mod.rules[i].head_name.equals(head_name)) {
            infos.push(RuleInfo{i, extract_guards(mod.rules[i])});
        }
    }
    total_rules_ = infos.size();
    node_count_ = 0;
    if (infos.empty()) {
        root_ = nullptr;
        return;
    }
    Vec<InputPathKey> used;
    root_ = build_node(infos.freeze(), used, 0);
}

const Value *RuleTrie::eval_input_path(const Value *input, const InputPathKey &path) const {
    const Value *cur = input;
    for (uint32_t i = 0; i < path.segments.len; ++i) {
        if (!cur) return nullptr;
        const Value *seg = path.segments[i];
        if (cur->kind == ValKind::Object && seg->kind == ValKind::String) {
            cur = cur->obj_get(seg->str_val);
        } else if (cur->kind == ValKind::Array && seg->kind == ValKind::Number) {
            cur = cur->arr_get(static_cast<int64_t>(seg->num_val));
        } else {
            return nullptr;
        }
    }
    return cur;
}

void RuleTrie::lookup_node(const RuleTrieNode *node, const Value *input, Vec<uint32_t> &out_rules, TrieStats &stats) const {
    if (!node) return;
    stats.nodes_visited++;
    if (node->is_leaf) {
        for (uint32_t i = 0; i < node->rule_ids.len; ++i) {
            out_rules.push(node->rule_ids[i]);
        }
        return;
    }
    const Value *v = eval_input_path(input, node->split_path);
    if (v) {
        for (uint32_t i = 0; i < node->edges.len; ++i) {
            if (value_equal(node->edges[i].match_val, v)) {
                lookup_node(node->edges[i].child, input, out_rules, stats);
                break;
            }
        }
    }
    if (node->wildcard) {
        lookup_node(node->wildcard, input, out_rules, stats);
    }
}

void RuleTrie::lookup(const Value *input, Vec<uint32_t> &out_rules, TrieStats &stats) const {
    stats.lookups++;
    stats.rules_total_possible += total_rules_;
    uint32_t before = out_rules.size();
    lookup_node(root_, input, out_rules, stats);
    uint32_t dispatched = out_rules.size() - before;
    stats.rules_dispatched += dispatched;
    if (total_rules_ >= dispatched) {
        stats.rules_pruned += (total_rules_ - dispatched);
    }
}

} // namespace rego
