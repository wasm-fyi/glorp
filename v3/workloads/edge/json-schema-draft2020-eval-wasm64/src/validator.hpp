#pragma once

#include "schema_compiler.hpp"

namespace js2020 {

enum class KeywordCode : uint8_t {
    None = 0,
    BoolFalse,
    Type,
    Const,
    Enum,
    Minimum,
    Maximum,
    ExclusiveMinimum,
    ExclusiveMaximum,
    MultipleOf,
    MinLength,
    MaxLength,
    Pattern,
    Format,
    MinItems,
    MaxItems,
    UniqueItems,
    PrefixItems,
    Items,
    Contains,
    MinContains,
    MaxContains,
    UnevaluatedItems,
    MinProperties,
    MaxProperties,
    Required,
    Properties,
    PatternProperties,
    AdditionalProperties,
    PropertyNames,
    DependentRequired,
    DependentSchemas,
    UnevaluatedProperties,
    AllOf,
    AnyOf,
    OneOf,
    Not,
    IfThenElse,
    Ref,
    DynamicRef,
    Count
};

struct EvalResult {
    bool valid = true;
    uint32_t error_count = 0;
    uint32_t nodes_visited = 0;
    uint32_t annotations_collected = 0;
    uint32_t max_depth = 0;
    KeywordCode first_error = KeywordCode::None;
    uint32_t keyword_errors[static_cast<uint32_t>(KeywordCode::Count)] = {};
};

class Validator {
public:
    Validator(Arena &arena, const CompiledSchema &schema)
        : arena_(arena), schema_(schema) {}

    EvalResult validate(const JsonVal *instance);

private:
    struct Annotations {
        uint64_t prop_mask = 0;
        bool all_props = false;
        uint64_t item_mask = 0;
        uint32_t prefix_items_end = 0;
        bool all_items = false;

        void mark_prop(uint32_t idx) {
            if (idx < 64) prop_mask |= (1ULL << idx);
        }
        bool is_prop_evaluated(uint32_t idx) const {
            if (all_props) return true;
            return idx < 64 ? ((prop_mask & (1ULL << idx)) != 0) : false;
        }
        void mark_item(uint32_t idx) {
            if (idx < 64) item_mask |= (1ULL << idx);
        }
        bool is_item_evaluated(uint32_t idx) const {
            if (all_items || idx < prefix_items_end) return true;
            return idx < 64 ? ((item_mask & (1ULL << idx)) != 0) : false;
        }
        void merge(const Annotations &o) {
            prop_mask |= o.prop_mask;
            all_props = all_props || o.all_props;
            item_mask |= o.item_mask;
            if (o.prefix_items_end > prefix_items_end) prefix_items_end = o.prefix_items_end;
            all_items = all_items || o.all_items;
        }
    };

    Arena &arena_;
    const CompiledSchema &schema_;
    EvalResult *res_ = nullptr;
    Vec<int32_t> dyn_scope_;
    bool record_errors_ = true;

    void record_err(KeywordCode kw);
    bool eval_node(int32_t node_id, const JsonVal *val, uint32_t depth, Annotations &out_ann);
    bool check_type(uint8_t mask, const JsonVal *val) const;
    bool check_unique_items(const JsonVal *arr);
    bool regex_matches(StrView pattern, StrView text) const;
    int32_t resolve_dynamic_anchor(StrView ref_str, int32_t fallback) const;
};

} // namespace js2020
