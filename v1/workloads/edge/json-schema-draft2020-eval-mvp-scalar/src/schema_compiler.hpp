#pragma once

#include "arena.hpp"
#include "formats.hpp"
#include "json_dom.hpp"

namespace js2020 {

static constexpr int32_t kInvalidNode = -1;

enum TypeMask : uint8_t {
    kTypeNull    = 1u << 0,
    kTypeBoolean = 1u << 1,
    kTypeObject  = 1u << 2,
    kTypeArray   = 1u << 3,
    kTypeNumber  = 1u << 4,
    kTypeInteger = 1u << 5,
    kTypeString  = 1u << 6
};

struct PropEntry {
    StrView key;
    int32_t schema_id;
};

struct DepReqEntry {
    StrView key;
    Slice<StrView> required_keys;
};

struct AnchorEntry {
    StrView name;
    int32_t node_id;
    bool is_dynamic;
};

struct PointerEntry {
    StrView pointer;
    int32_t node_id;
};

struct SchemaNode {
    bool is_bool_schema = false;
    bool bool_value = true;

    // Metadata / references
    StrView anchor;
    StrView dynamic_anchor;
    StrView ref_str;
    StrView dynamic_ref_str;
    int32_t ref_target = kInvalidNode;
    int32_t dynamic_ref_fallback = kInvalidNode;

    // Type / Enum / Const
    uint8_t type_mask = 0; // 0 means unconstrained
    const JsonVal *const_val = nullptr;
    Slice<const JsonVal *> enum_vals;

    // Numeric constraints
    bool has_minimum = false;
    bool has_maximum = false;
    bool has_excl_minimum = false;
    bool has_excl_maximum = false;
    bool has_multiple_of = false;
    double minimum = 0.0;
    double maximum = 0.0;
    double excl_minimum = 0.0;
    double excl_maximum = 0.0;
    double multiple_of = 0.0;

    // String constraints
    bool has_min_length = false;
    bool has_max_length = false;
    uint32_t min_length = 0;
    uint32_t max_length = 0;
    StrView pattern;
    FormatKind format = FormatKind::None;

    // Array constraints
    bool has_min_items = false;
    bool has_max_items = false;
    bool unique_items = false;
    bool has_min_contains = false;
    bool has_max_contains = false;
    uint32_t min_items = 0;
    uint32_t max_items = 0;
    uint32_t min_contains = 1;
    uint32_t max_contains = 0;
    Slice<int32_t> prefix_items;
    int32_t items = kInvalidNode;
    int32_t contains = kInvalidNode;
    int32_t unevaluated_items = kInvalidNode;

    // Object constraints
    bool has_min_properties = false;
    bool has_max_properties = false;
    uint32_t min_properties = 0;
    uint32_t max_properties = 0;
    Slice<StrView> required;
    Slice<PropEntry> properties;        // sorted by key
    Slice<PropEntry> pattern_properties;
    int32_t additional_properties = kInvalidNode;
    int32_t property_names = kInvalidNode;
    int32_t unevaluated_properties = kInvalidNode;
    Slice<DepReqEntry> dependent_required;
    Slice<PropEntry> dependent_schemas;

    // Logical applicators
    Slice<int32_t> all_of;
    Slice<int32_t> any_of;
    Slice<int32_t> one_of;
    int32_t not_schema = kInvalidNode;
    int32_t if_schema = kInvalidNode;
    int32_t then_schema = kInvalidNode;
    int32_t else_schema = kInvalidNode;
};

struct CompiledSchema {
    int32_t root_id = kInvalidNode;
    Slice<SchemaNode> nodes;
    Slice<AnchorEntry> anchors;
    Slice<PointerEntry> pointers;
    uint32_t resolved_refs = 0;

    int32_t find_anchor(StrView name, bool dynamic_only) const;
    int32_t find_pointer(StrView ptr) const;
};

class SchemaCompiler {
public:
    explicit SchemaCompiler(Arena &arena) : arena_(arena) {}
    CompiledSchema compile(const JsonVal *schema_doc);

private:
    Arena &arena_;
    Vec<SchemaNode> nodes_;
    Vec<AnchorEntry> anchors_;
    Vec<PointerEntry> pointers_;

    int32_t compile_node(const JsonVal *v, StrView pointer);
    StrView join_pointer(StrView base, StrView segment);
    int32_t resolve_ref_string(StrView ref, const CompiledSchema &cs);
    static uint8_t parse_type_name(StrView s);
};

} // namespace js2020
