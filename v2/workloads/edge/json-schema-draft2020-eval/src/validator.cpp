#include "validator.hpp"
#include <math.h>
#include "re.h"

namespace js2020 {

namespace {

constexpr uint32_t kMaxDepth = 64;

const PropEntry *find_prop_entry(Slice<PropEntry> props, StrView key) {
    uint32_t lo = 0, hi = props.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int cmp = props[mid].key.compare(key);
        if (cmp == 0) return &props[mid];
        if (cmp < 0) lo = mid + 1;
        else hi = mid;
    }
    return nullptr;
}

bool check_multiple_of(double val, double divisor) {
    if (divisor <= 0.0 || !isfinite(val) || !isfinite(divisor)) return false;
    double q = val / divisor;
    double nearest = floor(q + 0.5);
    double diff = fabs(q - nearest);
    return diff <= 1e-9 || (1.0 - diff) <= 1e-9;
}

} // namespace

void Validator::record_err(KeywordCode kw) {
    if (!record_errors_ || !res_) return;
    res_->error_count++;
    if (res_->first_error == KeywordCode::None) res_->first_error = kw;
    uint32_t idx = static_cast<uint32_t>(kw);
    if (idx < static_cast<uint32_t>(KeywordCode::Count)) {
        res_->keyword_errors[idx]++;
    }
}

bool Validator::check_type(uint8_t mask, const JsonVal *val) const {
    if (mask == 0) return true;
    switch (val->kind) {
        case JsonKind::Null:
            return (mask & kTypeNull) != 0;
        case JsonKind::Bool:
            return (mask & kTypeBoolean) != 0;
        case JsonKind::Object:
            return (mask & kTypeObject) != 0;
        case JsonKind::Array:
            return (mask & kTypeArray) != 0;
        case JsonKind::String:
            return (mask & kTypeString) != 0;
        case JsonKind::Int:
            return (mask & (kTypeNumber | kTypeInteger)) != 0;
        case JsonKind::Real:
            if (mask & kTypeNumber) return true;
            if ((mask & kTypeInteger) && val->is_integer_value()) return true;
            return false;
    }
    return false;
}

bool Validator::check_unique_items(const JsonVal *arr) {
    uint32_t n = arr->elems.len;
    if (n <= 1) return true;
    if (n <= 8) {
        for (uint32_t i = 0; i < n; ++i) {
            for (uint32_t j = i + 1; j < n; ++j) {
                if (json_deep_equal(arr->elems[i], arr->elems[j])) return false;
            }
        }
        return true;
    }
    // Open-addressed hash set keyed by canonical_hash
    uint32_t cap = 16;
    while (cap < n * 2) cap <<= 1;
    uint32_t mask = cap - 1;
    const JsonVal **table = arena_.alloc<const JsonVal *>(cap);
    for (uint32_t i = 0; i < n; ++i) {
        const JsonVal *el = arr->elems[i];
        uint32_t slot = static_cast<uint32_t>(el->canonical_hash) & mask;
        while (table[slot] != nullptr) {
            if (json_deep_equal(table[slot], el)) return false;
            slot = (slot + 1) & mask;
        }
        table[slot] = el;
    }
    return true;
}

bool Validator::regex_matches(StrView pattern, StrView text) const {
    if (pattern.empty()) return true;
    // Arena strings are null-terminated
    int match_len = 0;
    return re_match(pattern.data, text.data, &match_len) != -1;
}

int32_t Validator::resolve_dynamic_anchor(StrView ref_str, int32_t fallback) const {
    if (ref_str.len < 2 || ref_str.data[0] != '#' || ref_str.data[1] == '/') {
        return fallback;
    }
    StrView anchor_name(ref_str.data + 1, ref_str.len - 1);
    // Outermost dynamic scope matching anchor_name wins per Draft 2020-12
    for (uint32_t i = 0; i < dyn_scope_.size(); ++i) {
        int32_t sid = dyn_scope_[i];
        const SchemaNode &sn = schema_.nodes[sid];
        if (sn.dynamic_anchor.equals(anchor_name)) {
            return sid;
        }
    }
    return fallback;
}

bool Validator::eval_node(int32_t node_id, const JsonVal *val, uint32_t depth, Annotations &out_ann) {
    if (node_id == kInvalidNode || depth > kMaxDepth) return true;
    res_->nodes_visited++;
    if (depth > res_->max_depth) res_->max_depth = depth;

    const SchemaNode &n = schema_.nodes[node_id];
    if (n.is_bool_schema) {
        if (!n.bool_value) {
            record_err(KeywordCode::BoolFalse);
            return false;
        }
        return true;
    }

    bool pushed_dyn = false;
    if (!n.dynamic_anchor.empty()) {
        dyn_scope_.push(node_id);
        pushed_dyn = true;
    }

    bool ok = true;
    Annotations local_ann{};

    // 1. $ref and $dynamicRef (Draft 2020-12 allows sibling keywords!)
    if (n.ref_target != kInvalidNode) {
        Annotations ref_ann{};
        if (!eval_node(n.ref_target, val, depth + 1, ref_ann)) {
            record_err(KeywordCode::Ref);
            ok = false;
        } else {
            local_ann.merge(ref_ann);
        }
    }
    if (!n.dynamic_ref_str.empty()) {
        int32_t target = resolve_dynamic_anchor(n.dynamic_ref_str, n.dynamic_ref_fallback);
        if (target != kInvalidNode) {
            Annotations dref_ann{};
            if (!eval_node(target, val, depth + 1, dref_ann)) {
                record_err(KeywordCode::DynamicRef);
                ok = false;
            } else {
                local_ann.merge(dref_ann);
            }
        }
    }

    // 2. type / const / enum
    if (n.type_mask != 0 && !check_type(n.type_mask, val)) {
        record_err(KeywordCode::Type);
        ok = false;
    }
    if (n.const_val != nullptr && !json_deep_equal(val, n.const_val)) {
        record_err(KeywordCode::Const);
        ok = false;
    }
    if (!n.enum_vals.empty()) {
        bool matched = false;
        for (uint32_t i = 0; i < n.enum_vals.len; ++i) {
            if (json_deep_equal(val, n.enum_vals[i])) {
                matched = true;
                break;
            }
        }
        if (!matched) {
            record_err(KeywordCode::Enum);
            ok = false;
        }
    }

    // 3. Numeric keywords
    if (val->is_number()) {
        double d = val->as_double();
        if (n.has_minimum && d < n.minimum) {
            record_err(KeywordCode::Minimum);
            ok = false;
        }
        if (n.has_maximum && d > n.maximum) {
            record_err(KeywordCode::Maximum);
            ok = false;
        }
        if (n.has_excl_minimum && d <= n.excl_minimum) {
            record_err(KeywordCode::ExclusiveMinimum);
            ok = false;
        }
        if (n.has_excl_maximum && d >= n.excl_maximum) {
            record_err(KeywordCode::ExclusiveMaximum);
            ok = false;
        }
        if (n.has_multiple_of && !check_multiple_of(d, n.multiple_of)) {
            record_err(KeywordCode::MultipleOf);
            ok = false;
        }
    }

    // 4. String keywords
    if (val->is_string()) {
        if (n.has_min_length || n.has_max_length) {
            uint32_t cp_len = utf8_codepoint_len(val->str_val);
            if (n.has_min_length && cp_len < n.min_length) {
                record_err(KeywordCode::MinLength);
                ok = false;
            }
            if (n.has_max_length && cp_len > n.max_length) {
                record_err(KeywordCode::MaxLength);
                ok = false;
            }
        }
        if (!n.pattern.empty() && !regex_matches(n.pattern, val->str_val)) {
            record_err(KeywordCode::Pattern);
            ok = false;
        }
        if (n.format != FormatKind::None && !validate_format(n.format, val->str_val)) {
            record_err(KeywordCode::Format);
            ok = false;
        }
    }

    // 5. Array keywords
    if (val->is_array()) {
        uint32_t len = val->elems.len;
        if (n.has_min_items && len < n.min_items) {
            record_err(KeywordCode::MinItems);
            ok = false;
        }
        if (n.has_max_items && len > n.max_items) {
            record_err(KeywordCode::MaxItems);
            ok = false;
        }
        if (n.unique_items && !check_unique_items(val)) {
            record_err(KeywordCode::UniqueItems);
            ok = false;
        }
        uint32_t prefix_count = n.prefix_items.len;
        if (prefix_count > 0) {
            uint32_t limit = prefix_count < len ? prefix_count : len;
            for (uint32_t i = 0; i < limit; ++i) {
                Annotations dummy{};
                if (!eval_node(n.prefix_items[i], val->elems[i], depth + 1, dummy)) {
                    record_err(KeywordCode::PrefixItems);
                    ok = false;
                }
            }
            if (limit > local_ann.prefix_items_end) local_ann.prefix_items_end = limit;
            res_->annotations_collected += limit;
        }
        if (n.items != kInvalidNode) {
            for (uint32_t i = prefix_count; i < len; ++i) {
                Annotations dummy{};
                if (!eval_node(n.items, val->elems[i], depth + 1, dummy)) {
                    record_err(KeywordCode::Items);
                    ok = false;
                }
            }
            local_ann.all_items = true;
            res_->annotations_collected++;
        }
        if (n.contains != kInvalidNode) {
            uint32_t matches = 0;
            bool prev_rec = record_errors_;
            record_errors_ = false;
            for (uint32_t i = 0; i < len; ++i) {
                Annotations dummy{};
                if (eval_node(n.contains, val->elems[i], depth + 1, dummy)) {
                    matches++;
                    local_ann.mark_item(i);
                }
            }
            record_errors_ = prev_rec;
            uint32_t min_c = n.has_min_contains ? n.min_contains : 1;
            if (matches < min_c) {
                record_err(n.has_min_contains ? KeywordCode::MinContains : KeywordCode::Contains);
                ok = false;
            }
            if (n.has_max_contains && matches > n.max_contains) {
                record_err(KeywordCode::MaxContains);
                ok = false;
            }
        }
    }

    // 6. Object keywords
    if (val->is_object()) {
        uint32_t nprops = val->members.len;
        if (n.has_min_properties && nprops < n.min_properties) {
            record_err(KeywordCode::MinProperties);
            ok = false;
        }
        if (n.has_max_properties && nprops > n.max_properties) {
            record_err(KeywordCode::MaxProperties);
            ok = false;
        }
        for (uint32_t i = 0; i < n.required.len; ++i) {
            if (!val->find_key(n.required[i])) {
                record_err(KeywordCode::Required);
                ok = false;
            }
        }
        for (uint32_t i = 0; i < n.dependent_required.len; ++i) {
            if (val->find_key(n.dependent_required[i].key)) {
                Slice<StrView> reqs = n.dependent_required[i].required_keys;
                for (uint32_t j = 0; j < reqs.len; ++j) {
                    if (!val->find_key(reqs[j])) {
                        record_err(KeywordCode::DependentRequired);
                        ok = false;
                    }
                }
            }
        }
        for (uint32_t i = 0; i < n.dependent_schemas.len; ++i) {
            if (val->find_key(n.dependent_schemas[i].key)) {
                Annotations ds_ann{};
                if (!eval_node(n.dependent_schemas[i].schema_id, val, depth + 1, ds_ann)) {
                    record_err(KeywordCode::DependentSchemas);
                    ok = false;
                } else {
                    local_ann.merge(ds_ann);
                }
            }
        }

        // Check properties, patternProperties, propertyNames, additionalProperties
        for (uint32_t i = 0; i < nprops; ++i) {
            StrView k = val->members[i].key;
            const JsonVal *mv = val->members[i].val;
            bool matched_direct = false;

            if (n.property_names != kInvalidNode) {
                JsonVal key_val{};
                key_val.kind = JsonKind::String;
                key_val.str_val = k;
                Annotations dummy{};
                if (!eval_node(n.property_names, &key_val, depth + 1, dummy)) {
                    record_err(KeywordCode::PropertyNames);
                    ok = false;
                }
            }

            if (!n.properties.empty()) {
                if (const PropEntry *pe = find_prop_entry(n.properties, k)) {
                    matched_direct = true;
                    local_ann.mark_prop(i);
                    res_->annotations_collected++;
                    Annotations dummy{};
                    if (!eval_node(pe->schema_id, mv, depth + 1, dummy)) {
                        record_err(KeywordCode::Properties);
                        ok = false;
                    }
                }
            }
            for (uint32_t p = 0; p < n.pattern_properties.len; ++p) {
                if (regex_matches(n.pattern_properties[p].key, k)) {
                    matched_direct = true;
                    local_ann.mark_prop(i);
                    res_->annotations_collected++;
                    Annotations dummy{};
                    if (!eval_node(n.pattern_properties[p].schema_id, mv, depth + 1, dummy)) {
                        record_err(KeywordCode::PatternProperties);
                        ok = false;
                    }
                }
            }
            if (!matched_direct && n.additional_properties != kInvalidNode) {
                local_ann.mark_prop(i);
                res_->annotations_collected++;
                Annotations dummy{};
                if (!eval_node(n.additional_properties, mv, depth + 1, dummy)) {
                    record_err(KeywordCode::AdditionalProperties);
                    ok = false;
                }
            }
        }
    }

    // 7. Logical applicators: allOf, anyOf, oneOf, not, if/then/else
    for (uint32_t i = 0; i < n.all_of.len; ++i) {
        Annotations sub_ann{};
        if (!eval_node(n.all_of[i], val, depth + 1, sub_ann)) {
            record_err(KeywordCode::AllOf);
            ok = false;
        } else {
            local_ann.merge(sub_ann);
        }
    }

    if (!n.any_of.empty()) {
        bool any_ok = false;
        bool prev_rec = record_errors_;
        record_errors_ = false;
        for (uint32_t i = 0; i < n.any_of.len; ++i) {
            Annotations sub_ann{};
            if (eval_node(n.any_of[i], val, depth + 1, sub_ann)) {
                any_ok = true;
                local_ann.merge(sub_ann);
            }
        }
        record_errors_ = prev_rec;
        if (!any_ok) {
            record_err(KeywordCode::AnyOf);
            ok = false;
        }
    }

    if (!n.one_of.empty()) {
        uint32_t match_count = 0;
        Annotations matched_ann{};
        bool prev_rec = record_errors_;
        record_errors_ = false;
        for (uint32_t i = 0; i < n.one_of.len; ++i) {
            Annotations sub_ann{};
            if (eval_node(n.one_of[i], val, depth + 1, sub_ann)) {
                match_count++;
                if (match_count == 1) matched_ann = sub_ann;
            }
        }
        record_errors_ = prev_rec;
        if (match_count != 1) {
            record_err(KeywordCode::OneOf);
            ok = false;
        } else {
            local_ann.merge(matched_ann);
        }
    }

    if (n.not_schema != kInvalidNode) {
        bool prev_rec = record_errors_;
        record_errors_ = false;
        Annotations dummy{};
        bool inner_ok = eval_node(n.not_schema, val, depth + 1, dummy);
        record_errors_ = prev_rec;
        if (inner_ok) {
            record_err(KeywordCode::Not);
            ok = false;
        }
    }

    if (n.if_schema != kInvalidNode) {
        bool prev_rec = record_errors_;
        record_errors_ = false;
        Annotations if_ann{};
        bool cond = eval_node(n.if_schema, val, depth + 1, if_ann);
        record_errors_ = prev_rec;
        if (cond) {
            local_ann.merge(if_ann);
            if (n.then_schema != kInvalidNode) {
                Annotations then_ann{};
                if (!eval_node(n.then_schema, val, depth + 1, then_ann)) {
                    record_err(KeywordCode::IfThenElse);
                    ok = false;
                } else {
                    local_ann.merge(then_ann);
                }
            }
        } else {
            if (n.else_schema != kInvalidNode) {
                Annotations else_ann{};
                if (!eval_node(n.else_schema, val, depth + 1, else_ann)) {
                    record_err(KeywordCode::IfThenElse);
                    ok = false;
                } else {
                    local_ann.merge(else_ann);
                }
            }
        }
    }

    // 8. Draft 2020-12 unevaluatedItems & unevaluatedProperties (evaluated AFTER all sibling applicators!)
    if (val->is_array() && n.unevaluated_items != kInvalidNode) {
        for (uint32_t i = 0; i < val->elems.len; ++i) {
            if (!local_ann.is_item_evaluated(i)) {
                Annotations dummy{};
                if (!eval_node(n.unevaluated_items, val->elems[i], depth + 1, dummy)) {
                    record_err(KeywordCode::UnevaluatedItems);
                    ok = false;
                } else {
                    local_ann.mark_item(i);
                }
            }
        }
    }

    if (val->is_object() && n.unevaluated_properties != kInvalidNode) {
        for (uint32_t i = 0; i < val->members.len; ++i) {
            if (!local_ann.is_prop_evaluated(i)) {
                Annotations dummy{};
                if (!eval_node(n.unevaluated_properties, val->members[i].val, depth + 1, dummy)) {
                    record_err(KeywordCode::UnevaluatedProperties);
                    ok = false;
                } else {
                    local_ann.mark_prop(i);
                }
            }
        }
    }

    if (pushed_dyn) dyn_scope_.pop();
    if (ok) out_ann.merge(local_ann);
    return ok;
}

EvalResult Validator::validate(const JsonVal *instance) {
    EvalResult res{};
    res_ = &res;
    dyn_scope_.clear();
    record_errors_ = true;
    Annotations root_ann{};
    res.valid = eval_node(schema_.root_id, instance, 0, root_ann);
    res_ = nullptr;
    return res;
}

} // namespace js2020
