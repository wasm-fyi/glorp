#include "schema_compiler.hpp"

namespace js2020 {

namespace {

void sort_prop_entries(PropEntry *arr, uint32_t n) {
    for (uint32_t i = 1; i < n; ++i) {
        PropEntry tmp = arr[i];
        uint32_t j = i;
        while (j > 0 && arr[j - 1].key.compare(tmp.key) > 0) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = tmp;
    }
}

StrView escape_pointer_token(StrView token) {
    uint32_t extra = 0;
    for (uint32_t i = 0; i < token.len; ++i) {
        if (token.data[i] == '~' || token.data[i] == '/') extra++;
    }
    if (extra == 0) return token;
    char *buf = static_cast<char *>(glorp_malloc(token.len + extra + 1));
    uint32_t o = 0;
    for (uint32_t i = 0; i < token.len; ++i) {
        if (token.data[i] == '~') {
            buf[o++] = '~';
            buf[o++] = '0';
        } else if (token.data[i] == '/') {
            buf[o++] = '~';
            buf[o++] = '1';
        } else {
            buf[o++] = token.data[i];
        }
    }
    buf[o] = '\0';
    return StrView(buf, o);
}

StrView format_index_str(Arena &arena, uint32_t idx) {
    char tmp[16];
    uint32_t n = 0;
    if (idx == 0) {
        tmp[n++] = '0';
    } else {
        uint32_t v = idx;
        char rev[16];
        uint32_t rn = 0;
        while (v > 0) {
            rev[rn++] = static_cast<char>('0' + (v % 10));
            v /= 10;
        }
        for (uint32_t i = 0; i < rn; ++i) tmp[n++] = rev[rn - 1 - i];
    }
    return arena.copy_str(tmp, n);
}

} // namespace

int32_t CompiledSchema::find_anchor(StrView name, bool dynamic_only) const {
    for (uint32_t i = 0; i < anchors.len; ++i) {
        if (dynamic_only && !anchors[i].is_dynamic) continue;
        if (anchors[i].name.equals(name)) return anchors[i].node_id;
    }
    return kInvalidNode;
}

int32_t CompiledSchema::find_pointer(StrView ptr) const {
    for (uint32_t i = 0; i < pointers.len; ++i) {
        if (pointers[i].pointer.equals(ptr)) return pointers[i].node_id;
    }
    return kInvalidNode;
}

uint8_t SchemaCompiler::parse_type_name(StrView s) {
    if (s.equals_cstr("null")) return kTypeNull;
    if (s.equals_cstr("boolean")) return kTypeBoolean;
    if (s.equals_cstr("object")) return kTypeObject;
    if (s.equals_cstr("array")) return kTypeArray;
    if (s.equals_cstr("number")) return kTypeNumber;
    if (s.equals_cstr("integer")) return kTypeInteger;
    if (s.equals_cstr("string")) return kTypeString;
    return 0;
}

StrView SchemaCompiler::join_pointer(StrView base, StrView segment) {
    StrView esc = escape_pointer_token(segment);
    uint32_t total = base.len + 1 + esc.len;
    char *buf = static_cast<char *>(glorp_malloc(total + 1));
    uint32_t o = 0;
    if (base.len > 0) {
        memcpy(buf, base.data, base.len);
        o += base.len;
    }
    buf[o++] = '/';
    if (esc.len > 0) {
        memcpy(buf + o, esc.data, esc.len);
        o += esc.len;
    }
    buf[o] = '\0';
    return StrView(buf, o);
}

int32_t SchemaCompiler::compile_node(const JsonVal *v, StrView pointer) {
    if (!v) return kInvalidNode;
    int32_t id = static_cast<int32_t>(nodes_.size());
    SchemaNode blank{};
    nodes_.push(blank);
    pointers_.push(PointerEntry{pointer, id});

    if (v->is_bool()) {
        nodes_[id].is_bool_schema = true;
        nodes_[id].bool_value = v->bool_val;
        return id;
    }
    if (!v->is_object()) {
        nodes_[id].is_bool_schema = true;
        nodes_[id].bool_value = true;
        return id;
    }

    // Compile $defs and definitions first so all subschemas are registered in pointers_
    if (const JsonVal *defs = v->find_key_cstr("$defs")) {
        if (defs->is_object()) {
            StrView defs_ptr = join_pointer(pointer, StrView::from_cstr("$defs"));
            for (uint32_t i = 0; i < defs->members.len; ++i) {
                StrView child_ptr = join_pointer(defs_ptr, defs->members[i].key);
                compile_node(defs->members[i].val, child_ptr);
            }
        }
    }
    if (const JsonVal *defs = v->find_key_cstr("definitions")) {
        if (defs->is_object()) {
            StrView defs_ptr = join_pointer(pointer, StrView::from_cstr("definitions"));
            for (uint32_t i = 0; i < defs->members.len; ++i) {
                StrView child_ptr = join_pointer(defs_ptr, defs->members[i].key);
                compile_node(defs->members[i].val, child_ptr);
            }
        }
    }

    // Anchors & refs
    if (const JsonVal *anc = v->find_key_cstr("$anchor")) {
        if (anc->is_string()) {
            nodes_[id].anchor = anc->str_val;
            anchors_.push(AnchorEntry{anc->str_val, id, false});
        }
    }
    if (const JsonVal *danc = v->find_key_cstr("$dynamicAnchor")) {
        if (danc->is_string()) {
            nodes_[id].dynamic_anchor = danc->str_val;
            anchors_.push(AnchorEntry{danc->str_val, id, true});
        }
    }
    if (const JsonVal *ref = v->find_key_cstr("$ref")) {
        if (ref->is_string()) nodes_[id].ref_str = ref->str_val;
    }
    if (const JsonVal *dref = v->find_key_cstr("$dynamicRef")) {
        if (dref->is_string()) nodes_[id].dynamic_ref_str = dref->str_val;
    }

    // Type
    if (const JsonVal *t = v->find_key_cstr("type")) {
        uint8_t mask = 0;
        if (t->is_string()) {
            mask = parse_type_name(t->str_val);
        } else if (t->is_array()) {
            for (uint32_t i = 0; i < t->elems.len; ++i) {
                if (t->elems[i]->is_string()) mask |= parse_type_name(t->elems[i]->str_val);
            }
        }
        nodes_[id].type_mask = mask;
    }

    // Const & Enum
    if (const JsonVal *c = v->find_key_cstr("const")) {
        nodes_[id].const_val = c;
    }
    if (const JsonVal *e = v->find_key_cstr("enum")) {
        if (e->is_array()) {
            nodes_[id].enum_vals = e->elems;
        }
    }

    // Numeric
    if (const JsonVal *x = v->find_key_cstr("minimum")) {
        if (x->is_number()) {
            nodes_[id].has_minimum = true;
            nodes_[id].minimum = x->as_double();
        }
    }
    if (const JsonVal *x = v->find_key_cstr("maximum")) {
        if (x->is_number()) {
            nodes_[id].has_maximum = true;
            nodes_[id].maximum = x->as_double();
        }
    }
    if (const JsonVal *x = v->find_key_cstr("exclusiveMinimum")) {
        if (x->is_number()) {
            nodes_[id].has_excl_minimum = true;
            nodes_[id].excl_minimum = x->as_double();
        }
    }
    if (const JsonVal *x = v->find_key_cstr("exclusiveMaximum")) {
        if (x->is_number()) {
            nodes_[id].has_excl_maximum = true;
            nodes_[id].excl_maximum = x->as_double();
        }
    }
    if (const JsonVal *x = v->find_key_cstr("multipleOf")) {
        if (x->is_number() && x->as_double() > 0.0) {
            nodes_[id].has_multiple_of = true;
            nodes_[id].multiple_of = x->as_double();
        }
    }

    // String
    if (const JsonVal *x = v->find_key_cstr("minLength")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_min_length = true;
            nodes_[id].min_length = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("maxLength")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_max_length = true;
            nodes_[id].max_length = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("pattern")) {
        if (x->is_string()) nodes_[id].pattern = x->str_val;
    }
    if (const JsonVal *x = v->find_key_cstr("format")) {
        if (x->is_string()) nodes_[id].format = parse_format_kind(x->str_val);
    }

    // Array
    if (const JsonVal *x = v->find_key_cstr("minItems")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_min_items = true;
            nodes_[id].min_items = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("maxItems")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_max_items = true;
            nodes_[id].max_items = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("uniqueItems")) {
        if (x->is_bool()) nodes_[id].unique_items = x->bool_val;
    }
    if (const JsonVal *x = v->find_key_cstr("minContains")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_min_contains = true;
            nodes_[id].min_contains = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("maxContains")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_max_contains = true;
            nodes_[id].max_contains = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *pi = v->find_key_cstr("prefixItems")) {
        if (pi->is_array() && pi->elems.len > 0) {
            int32_t *ids = arena_.alloc<int32_t>(pi->elems.len);
            StrView p = join_pointer(pointer, StrView::from_cstr("prefixItems"));
            for (uint32_t i = 0; i < pi->elems.len; ++i) {
                ids[i] = compile_node(pi->elems[i], join_pointer(p, format_index_str(arena_, i)));
            }
            nodes_[id].prefix_items = Slice<int32_t>{ids, pi->elems.len};
        }
    }
    if (const JsonVal *it = v->find_key_cstr("items")) {
        int32_t cid = compile_node(it, join_pointer(pointer, StrView::from_cstr("items")));
        nodes_[id].items = cid;
    }
    if (const JsonVal *ct = v->find_key_cstr("contains")) {
        int32_t cid = compile_node(ct, join_pointer(pointer, StrView::from_cstr("contains")));
        nodes_[id].contains = cid;
    }
    if (const JsonVal *ui = v->find_key_cstr("unevaluatedItems")) {
        int32_t cid = compile_node(ui, join_pointer(pointer, StrView::from_cstr("unevaluatedItems")));
        nodes_[id].unevaluated_items = cid;
    }

    // Object
    if (const JsonVal *x = v->find_key_cstr("minProperties")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_min_properties = true;
            nodes_[id].min_properties = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *x = v->find_key_cstr("maxProperties")) {
        if (x->is_number() && x->as_double() >= 0.0) {
            nodes_[id].has_max_properties = true;
            nodes_[id].max_properties = static_cast<uint32_t>(x->as_double());
        }
    }
    if (const JsonVal *req = v->find_key_cstr("required")) {
        if (req->is_array() && req->elems.len > 0) {
            StrView *keys = arena_.alloc<StrView>(req->elems.len);
            uint32_t cnt = 0;
            for (uint32_t i = 0; i < req->elems.len; ++i) {
                if (req->elems[i]->is_string()) keys[cnt++] = req->elems[i]->str_val;
            }
            nodes_[id].required = Slice<StrView>{keys, cnt};
        }
    }
    if (const JsonVal *props = v->find_key_cstr("properties")) {
        if (props->is_object() && props->members.len > 0) {
            PropEntry *entries = arena_.alloc<PropEntry>(props->members.len);
            StrView base = join_pointer(pointer, StrView::from_cstr("properties"));
            for (uint32_t i = 0; i < props->members.len; ++i) {
                entries[i].key = props->members[i].key;
                entries[i].schema_id = compile_node(props->members[i].val, join_pointer(base, props->members[i].key));
            }
            sort_prop_entries(entries, props->members.len);
            nodes_[id].properties = Slice<PropEntry>{entries, props->members.len};
        }
    }
    if (const JsonVal *pprops = v->find_key_cstr("patternProperties")) {
        if (pprops->is_object() && pprops->members.len > 0) {
            PropEntry *entries = arena_.alloc<PropEntry>(pprops->members.len);
            StrView base = join_pointer(pointer, StrView::from_cstr("patternProperties"));
            for (uint32_t i = 0; i < pprops->members.len; ++i) {
                entries[i].key = pprops->members[i].key;
                entries[i].schema_id = compile_node(pprops->members[i].val, join_pointer(base, pprops->members[i].key));
            }
            nodes_[id].pattern_properties = Slice<PropEntry>{entries, pprops->members.len};
        }
    }
    if (const JsonVal *ap = v->find_key_cstr("additionalProperties")) {
        int32_t cid = compile_node(ap, join_pointer(pointer, StrView::from_cstr("additionalProperties")));
        nodes_[id].additional_properties = cid;
    }
    if (const JsonVal *pn = v->find_key_cstr("propertyNames")) {
        int32_t cid = compile_node(pn, join_pointer(pointer, StrView::from_cstr("propertyNames")));
        nodes_[id].property_names = cid;
    }
    if (const JsonVal *up = v->find_key_cstr("unevaluatedProperties")) {
        int32_t cid = compile_node(up, join_pointer(pointer, StrView::from_cstr("unevaluatedProperties")));
        nodes_[id].unevaluated_properties = cid;
    }
    if (const JsonVal *dr = v->find_key_cstr("dependentRequired")) {
        if (dr->is_object() && dr->members.len > 0) {
            DepReqEntry *entries = arena_.alloc<DepReqEntry>(dr->members.len);
            for (uint32_t i = 0; i < dr->members.len; ++i) {
                entries[i].key = dr->members[i].key;
                const JsonVal *arr = dr->members[i].val;
                if (arr->is_array() && arr->elems.len > 0) {
                    StrView *rk = arena_.alloc<StrView>(arr->elems.len);
                    uint32_t cnt = 0;
                    for (uint32_t j = 0; j < arr->elems.len; ++j) {
                        if (arr->elems[j]->is_string()) rk[cnt++] = arr->elems[j]->str_val;
                    }
                    entries[i].required_keys = Slice<StrView>{rk, cnt};
                }
            }
            nodes_[id].dependent_required = Slice<DepReqEntry>{entries, dr->members.len};
        }
    }
    if (const JsonVal *ds = v->find_key_cstr("dependentSchemas")) {
        if (ds->is_object() && ds->members.len > 0) {
            PropEntry *entries = arena_.alloc<PropEntry>(ds->members.len);
            StrView base = join_pointer(pointer, StrView::from_cstr("dependentSchemas"));
            for (uint32_t i = 0; i < ds->members.len; ++i) {
                entries[i].key = ds->members[i].key;
                entries[i].schema_id = compile_node(ds->members[i].val, join_pointer(base, ds->members[i].key));
            }
            nodes_[id].dependent_schemas = Slice<PropEntry>{entries, ds->members.len};
        }
    }

    // Applicators: allOf, anyOf, oneOf, not, if/then/else
    auto compile_schema_array = [&](const char *kw) -> Slice<int32_t> {
        const JsonVal *arr = v->find_key_cstr(kw);
        if (!arr || !arr->is_array() || arr->elems.len == 0) return {};
        int32_t *ids = arena_.alloc<int32_t>(arr->elems.len);
        StrView base = join_pointer(pointer, StrView::from_cstr(kw));
        for (uint32_t i = 0; i < arr->elems.len; ++i) {
            ids[i] = compile_node(arr->elems[i], join_pointer(base, format_index_str(arena_, i)));
        }
        return Slice<int32_t>{ids, arr->elems.len};
    };

    nodes_[id].all_of = compile_schema_array("allOf");
    nodes_[id].any_of = compile_schema_array("anyOf");
    nodes_[id].one_of = compile_schema_array("oneOf");

    if (const JsonVal *nt = v->find_key_cstr("not")) {
        int32_t cid = compile_node(nt, join_pointer(pointer, StrView::from_cstr("not")));
        nodes_[id].not_schema = cid;
    }
    if (const JsonVal *ifs = v->find_key_cstr("if")) {
        int32_t cid = compile_node(ifs, join_pointer(pointer, StrView::from_cstr("if")));
        nodes_[id].if_schema = cid;
    }
    if (const JsonVal *ths = v->find_key_cstr("then")) {
        int32_t cid = compile_node(ths, join_pointer(pointer, StrView::from_cstr("then")));
        nodes_[id].then_schema = cid;
    }
    if (const JsonVal *els = v->find_key_cstr("else")) {
        int32_t cid = compile_node(els, join_pointer(pointer, StrView::from_cstr("else")));
        nodes_[id].else_schema = cid;
    }

    return id;
}

int32_t SchemaCompiler::resolve_ref_string(StrView ref, const CompiledSchema &cs) {
    if (ref.empty()) return kInvalidNode;
    if (ref.equals_cstr("#")) return cs.root_id;
    if (ref.len >= 2 && ref.data[0] == '#') {
        StrView frag(ref.data + 1, ref.len - 1);
        if (frag.data[0] == '/') {
            return cs.find_pointer(frag);
        }
        return cs.find_anchor(frag, false);
    }
    return kInvalidNode;
}

CompiledSchema SchemaCompiler::compile(const JsonVal *schema_doc) {
    CompiledSchema cs{};
    cs.root_id = compile_node(schema_doc, StrView("", 0));
    cs.nodes = nodes_.freeze();
    cs.anchors = anchors_.freeze();
    cs.pointers = pointers_.freeze();

    // Pass 2: resolve all $ref and $dynamicRef targets into direct DAG edges
    for (uint32_t i = 0; i < cs.nodes.len; ++i) {
        SchemaNode &node = cs.nodes[i];
        if (!node.ref_str.empty()) {
            node.ref_target = resolve_ref_string(node.ref_str, cs);
            if (node.ref_target != kInvalidNode) cs.resolved_refs++;
        }
        if (!node.dynamic_ref_str.empty()) {
            node.dynamic_ref_fallback = resolve_ref_string(node.dynamic_ref_str, cs);
            if (node.dynamic_ref_fallback != kInvalidNode) cs.resolved_refs++;
        }
    }
    return cs;
}

} // namespace js2020
