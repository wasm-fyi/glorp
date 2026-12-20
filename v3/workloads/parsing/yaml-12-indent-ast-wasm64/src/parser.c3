module parser;

import types;
import lexer;

struct YamlParser {
    types::YamlStream* ys;
    char* src;
    uint len;
    types::LexState st;
    types::Token cur;
    uint block_parent_indent;
}

fn void advance(YamlParser* p) @noinline {
    types::TokenState ts = lexer::next_token(p.ys, p.src, p.len, p.st, p.block_parent_indent);
    p.cur = ts.tok;
    p.st = ts.state;
}

fn types::TokenState peek_next(YamlParser* p) {
    return lexer::next_token(p.ys, p.src, p.len, p.st, p.block_parent_indent);
}

fn void register_anchor(types::YamlStream* ys, types::StrRef name, int node_id) {
    if (name.len == 0) return;
    for (uint i = 0; i < ys.num_anchors; i++) {
        if (types::strref_eq(ys, ys.anchors[i].name, name)) {
            ys.anchors[i].node_id = node_id;
            return;
        }
    }
    if (ys.num_anchors < types::MAX_ANCHORS) {
        ys.anchors[ys.num_anchors++] = { name, node_id };
    }
}

fn int lookup_anchor(types::YamlStream* ys, types::StrRef name) {
    for (uint i = 0; i < ys.num_anchors; i++) {
        if (types::strref_eq(ys, ys.anchors[i].name, name)) {
            return ys.anchors[i].node_id;
        }
    }
    return -1;
}

fn int clone_subtree(types::YamlStream* ys, int src_id, int depth) {
    if (src_id < 0 || depth > 24) return -1;
    types::YamlNode* s = &ys.nodes[src_id];
    int copy_id = types::alloc_yaml_node(ys, s.kind);
    if (copy_id < 0) return -1;
    ys.nodes[copy_id].style = s.style;
    ys.nodes[copy_id].text = s.text;
    ys.nodes[copy_id].key = s.key;
    ys.nodes[copy_id].tag = s.tag;
    ys.nodes[copy_id].bool_val = s.bool_val;
    ys.nodes[copy_id].int_val = s.int_val;
    ys.nodes[copy_id].float_val = s.float_val;

    int c = s.first_child;
    while (c >= 0) {
        int c_copy = clone_subtree(ys, c, depth + 1);
        if (c_copy >= 0) {
            types::append_child(ys, copy_id, c_copy);
        }
        c = ys.nodes[c].next_sibling;
    }
    return copy_id;
}

fn bool parse_int_base(char* s, uint len, long* out_v) {
    if (len == 0) return false;
    uint i = 0;
    bool neg = false;
    if (s[0] == '-') { neg = true; i = 1; }
    else if (s[0] == '+') { i = 1; }
    if (i >= len) return false;

    ulong base = 10;
    if (i + 1 < len && s[i] == '0') {
        if (s[i + 1] == 'x' || s[i + 1] == 'X') { base = 16; i += 2; }
        else if (s[i + 1] == 'o' || s[i + 1] == 'O') { base = 8; i += 2; }
    }
    if (i >= len) return false;
    ulong acc = 0;
    while (i < len) {
        char c = s[i++];
        ulong d = 0;
        if (c >= '0' && c <= '9') { d = (ulong)(c - '0'); }
        else if (base == 16 && c >= 'a' && c <= 'f') { d = (ulong)(c - 'a' + 10); }
        else if (base == 16 && c >= 'A' && c <= 'F') { d = (ulong)(c - 'A' + 10); }
        else { return false; }
        if (d >= base) return false;
        acc = acc * base + d;
    }
    *out_v = neg ? -(long)acc : (long)acc;
    return true;
}

fn bool parse_simple_float(char* s, uint len, double* out_f) {
    if (len == 0) return false;
    uint i = 0;
    bool neg = false;
    if (s[0] == '-') { neg = true; i = 1; }
    else if (s[0] == '+') { i = 1; }

    // Check .inf / .nan
    if (len - i == 4 && s[i] == '.' && (s[i + 1] == 'i' || s[i + 1] == 'I') &&
        (s[i + 2] == 'n' || s[i + 2] == 'N') && (s[i + 3] == 'f' || s[i + 3] == 'F')) {
        *out_f = neg ? -1.0e300 : 1.0e300;
        return true;
    }
    if (len - i == 4 && s[i] == '.' && (s[i + 1] == 'n' || s[i + 1] == 'N') &&
        (s[i + 2] == 'a' || s[i + 2] == 'A') && (s[i + 3] == 'n' || s[i + 3] == 'N')) {
        *out_f = 0.0;
        return true;
    }

    bool saw_dot = false;
    bool saw_digit = false;
    double int_part = 0.0;
    double frac_part = 0.0;
    double frac_div = 1.0;

    while (i < len) {
        char c = s[i++];
        if (c == '.' && !saw_dot) {
            saw_dot = true;
            continue;
        }
        if (c >= '0' && c <= '9') {
            saw_digit = true;
            if (!saw_dot) {
                int_part = int_part * 10.0 + (double)(c - '0');
            } else {
                frac_div *= 10.0;
                frac_part += (double)(c - '0') / frac_div;
            }
        } else {
            return false;
        }
    }
    if (!saw_digit || !saw_dot) return false;
    double val = int_part + frac_part;
    *out_f = neg ? -val : val;
    return true;
}

fn void resolve_scalar_type(types::YamlStream* ys, int nid, types::ScalarStyle style, types::StrRef tag) {
    types::YamlNode* n = &ys.nodes[nid];
    n.style = style;
    n.tag = tag;
    char* p = &ys.pool[n.text.off];
    uint len = n.text.len;

    if (tag.len > 0) {
        if (types::strref_eq_lit(ys, tag, "!!str", 5)) { n.kind = YAML_STR; return; }
        if (types::strref_eq_lit(ys, tag, "!!null", 6)) { n.kind = YAML_NULL; return; }
        if (types::strref_eq_lit(ys, tag, "!!bool", 6)) {
            n.kind = YAML_BOOL;
            n.bool_val = types::strref_eq_lit(ys, n.text, "true", 4) || types::strref_eq_lit(ys, n.text, "True", 4);
            return;
        }
        if (types::strref_eq_lit(ys, tag, "!!int", 5)) {
            long iv = 0;
            if (parse_int_base(p, len, &iv)) { n.kind = YAML_INT; n.int_val = iv; return; }
        }
        if (types::strref_eq_lit(ys, tag, "!!float", 7)) {
            long iv = 0;
            double fv = 0.0;
            if (parse_simple_float(p, len, &fv)) { n.kind = YAML_FLOAT; n.float_val = fv; return; }
            if (parse_int_base(p, len, &iv)) { n.kind = YAML_FLOAT; n.float_val = (double)iv; return; }
        }
    }

    if (style != STYLE_PLAIN) {
        n.kind = YAML_STR;
        return;
    }

    if (len == 0 || types::strref_eq_lit(ys, n.text, "~", 1) ||
        types::strref_eq_lit(ys, n.text, "null", 4) ||
        types::strref_eq_lit(ys, n.text, "Null", 4) ||
        types::strref_eq_lit(ys, n.text, "NULL", 4)) {
        n.kind = YAML_NULL;
        return;
    }
    if (types::strref_eq_lit(ys, n.text, "true", 4) || types::strref_eq_lit(ys, n.text, "True", 4) ||
        types::strref_eq_lit(ys, n.text, "TRUE", 4)) {
        n.kind = YAML_BOOL;
        n.bool_val = true;
        return;
    }
    if (types::strref_eq_lit(ys, n.text, "false", 5) || types::strref_eq_lit(ys, n.text, "False", 5) ||
        types::strref_eq_lit(ys, n.text, "FALSE", 5)) {
        n.kind = YAML_BOOL;
        n.bool_val = false;
        return;
    }
    long iv = 0;
    if (parse_int_base(p, len, &iv)) {
        n.kind = YAML_INT;
        n.int_val = iv;
        return;
    }
    double fv = 0.0;
    if (parse_simple_float(p, len, &fv)) {
        n.kind = YAML_FLOAT;
        n.float_val = fv;
        return;
    }
    n.kind = YAML_STR;
}

fn bool map_has_key(types::YamlStream* ys, int map_id, types::StrRef key) {
    int c = ys.nodes[map_id].first_child;
    while (c >= 0) {
        if (types::strref_eq(ys, ys.nodes[c].key, key)) return true;
        c = ys.nodes[c].next_sibling;
    }
    return false;
}

fn void map_put_child(types::YamlStream* ys, int map_id, types::StrRef key, int val_id) {
    ys.nodes[val_id].key = key;
    int prev = -1;
    int c = ys.nodes[map_id].first_child;
    while (c >= 0) {
        if (types::strref_eq(ys, ys.nodes[c].key, key)) {
            int nxt = ys.nodes[c].next_sibling;
            ys.nodes[val_id].parent = map_id;
            ys.nodes[val_id].next_sibling = nxt;
            if (prev < 0) {
                ys.nodes[map_id].first_child = val_id;
            } else {
                ys.nodes[prev].next_sibling = val_id;
            }
            if (ys.nodes[map_id].last_child == c) {
                ys.nodes[map_id].last_child = val_id;
            }
            return;
        }
        prev = c;
        c = ys.nodes[c].next_sibling;
    }
    types::append_child(ys, map_id, val_id);
}

fn void merge_map_into(types::YamlStream* ys, int dst_map, int src_node) {
    if (src_node < 0) return;
    if (ys.nodes[src_node].kind == YAML_MAP) {
        int c = ys.nodes[src_node].first_child;
        while (c >= 0) {
            if (!map_has_key(ys, dst_map, ys.nodes[c].key)) {
                int cp = clone_subtree(ys, c, 0);
                if (cp >= 0) {
                    ys.nodes[cp].key = ys.nodes[c].key;
                    types::append_child(ys, dst_map, cp);
                    ys.merge_count++;
                }
            }
            c = ys.nodes[c].next_sibling;
        }
    } else if (ys.nodes[src_node].kind == YAML_SEQ) {
        int elem = ys.nodes[src_node].first_child;
        while (elem >= 0) {
            merge_map_into(ys, dst_map, elem);
            elem = ys.nodes[elem].next_sibling;
        }
    }
}

fn int parse_flow_value(YamlParser* p) {
    types::StrRef tag = { 0, 0 };
    types::StrRef anchor = { 0, 0 };
    for (int k = 0; k < 2; k++) {
        if (p.cur.kind == TOK_TAG) {
            tag = { p.cur.pool_off, p.cur.pool_len };
            advance(p);
        } else if (p.cur.kind == TOK_ANCHOR) {
            anchor = { p.cur.pool_off, p.cur.pool_len };
            advance(p);
        }
    }

    int nid = -1;
    if (p.cur.kind == TOK_FLOW_LBRACK) {
        p.ys.flow_count++;
        nid = types::alloc_yaml_node(p.ys, YAML_SEQ);
        if (nid < 0) return -1;
        advance(p);
        while (p.cur.kind != TOK_FLOW_RBRACK && p.cur.kind != TOK_EOF) {
            int elem = parse_flow_value(p);
            if (elem >= 0) types::append_child(p.ys, nid, elem);
            if (p.cur.kind == TOK_FLOW_COMMA) { advance(p); }
            else { break; }
        }
        if (p.cur.kind == TOK_FLOW_RBRACK) advance(p);
    } else if (p.cur.kind == TOK_FLOW_LBRACE) {
        p.ys.flow_count++;
        nid = types::alloc_yaml_node(p.ys, YAML_MAP);
        if (nid < 0) return -1;
        advance(p);
        while (p.cur.kind != TOK_FLOW_RBRACE && p.cur.kind != TOK_EOF) {
            types::StrRef kref = { 0, 0 };
            if (p.cur.kind == TOK_SCALAR_PLAIN || p.cur.kind == TOK_SCALAR_SINGLE || p.cur.kind == TOK_SCALAR_DOUBLE) {
                kref = { p.cur.pool_off, p.cur.pool_len };
                advance(p);
            } else {
                break;
            }
            if (p.cur.kind == TOK_MAP_COLON) advance(p);
            int val = parse_flow_value(p);
            if (val >= 0) {
                if (types::strref_eq_lit(p.ys, kref, "<<", 2)) {
                    merge_map_into(p.ys, nid, val);
                } else {
                    map_put_child(p.ys, nid, kref, val);
                }
            }
            if (p.cur.kind == TOK_FLOW_COMMA) { advance(p); }
            else { break; }
        }
        if (p.cur.kind == TOK_FLOW_RBRACE) advance(p);
    } else if (p.cur.kind == TOK_ALIAS) {
        p.ys.alias_count++;
        int target = lookup_anchor(p.ys, { p.cur.pool_off, p.cur.pool_len });
        advance(p);
        nid = (target >= 0) ? clone_subtree(p.ys, target, 0) : types::alloc_yaml_node(p.ys, YAML_NULL);
    } else if (p.cur.kind == TOK_SCALAR_PLAIN || p.cur.kind == TOK_SCALAR_SINGLE || p.cur.kind == TOK_SCALAR_DOUBLE) {
        types::ScalarStyle st = STYLE_PLAIN;
        if (p.cur.kind == TOK_SCALAR_SINGLE) { st = STYLE_SINGLE; }
        else if (p.cur.kind == TOK_SCALAR_DOUBLE) { st = STYLE_DOUBLE; }
        nid = types::alloc_yaml_node(p.ys, YAML_STR);
        if (nid >= 0) {
            p.ys.nodes[nid].text = { p.cur.pool_off, p.cur.pool_len };
            resolve_scalar_type(p.ys, nid, st, tag);
        }
        advance(p);
    } else {
        nid = types::alloc_yaml_node(p.ys, YAML_NULL);
    }

    if (nid >= 0 && anchor.len > 0) {
        p.ys.nodes[nid].anchor = anchor;
        register_anchor(p.ys, anchor, nid);
    }
    return nid;
}

fn bool is_scalar_tok(types::TokenKind k) @inline {
    return k == TOK_SCALAR_PLAIN || k == TOK_SCALAR_SINGLE || k == TOK_SCALAR_DOUBLE ||
           k == TOK_SCALAR_LITERAL || k == TOK_SCALAR_FOLDED;
}

// Parses a block node starting at `min_indent` or returning ParseOutcome multi-value
fn types::ParseOutcome parse_block_node(YamlParser* p, uint min_indent) {
    if (p.cur.kind == TOK_EOF || p.cur.kind == TOK_DOC_START || p.cur.kind == TOK_DOC_END) {
        int n = types::alloc_yaml_node(p.ys, YAML_NULL);
        return { n, p.st };
    }
    if (p.cur.indent < min_indent) {
        int n = types::alloc_yaml_node(p.ys, YAML_NULL);
        return { n, p.st };
    }

    types::StrRef tag = { 0, 0 };
    types::StrRef anchor = { 0, 0 };
    uint entry_line = p.cur.line;
    uint entry_indent = p.cur.indent;
    bool saw_props = false;

    for (int k = 0; k < 2; k++) {
        if (p.cur.kind == TOK_TAG) {
            tag = { p.cur.pool_off, p.cur.pool_len };
            saw_props = true;
            advance(p);
        } else if (p.cur.kind == TOK_ANCHOR) {
            anchor = { p.cur.pool_off, p.cur.pool_len };
            saw_props = true;
            advance(p);
        }
    }

    // If properties were on their own line before a child block, use the child's indent
    if (saw_props && p.cur.line > entry_line && p.cur.indent < min_indent) {
        int n = types::alloc_yaml_node(p.ys, YAML_NULL);
        if (n >= 0 && anchor.len > 0) register_anchor(p.ys, anchor, n);
        return { n, p.st };
    }

    int nid = -1;
    uint node_indent = saw_props && p.cur.line > entry_line ? p.cur.indent : entry_indent;

    if (p.cur.kind == TOK_FLOW_LBRACK || p.cur.kind == TOK_FLOW_LBRACE) {
        nid = parse_flow_value(p);
    } else if (p.cur.kind == TOK_ALIAS) {
        p.ys.alias_count++;
        int target = lookup_anchor(p.ys, { p.cur.pool_off, p.cur.pool_len });
        advance(p);
        nid = (target >= 0) ? clone_subtree(p.ys, target, 0) : types::alloc_yaml_node(p.ys, YAML_NULL);
    } else if (p.cur.kind == TOK_SEQ_DASH) {
        nid = parse_block_seq(p, node_indent);
    } else if (p.cur.kind == TOK_KEY_QMARK) {
        nid = parse_block_map(p, node_indent);
    } else if (is_scalar_tok(p.cur.kind)) {
        // Check if followed on the same line by `:` -> block mapping!
        types::TokenState nxt = peek_next(p);
        if (nxt.tok.kind == TOK_MAP_COLON && nxt.tok.line == p.cur.line) {
            nid = parse_block_map(p, node_indent);
        } else {
            types::ScalarStyle st = STYLE_PLAIN;
            if (p.cur.kind == TOK_SCALAR_SINGLE) { st = STYLE_SINGLE; }
            else if (p.cur.kind == TOK_SCALAR_DOUBLE) { st = STYLE_DOUBLE; }
            else if (p.cur.kind == TOK_SCALAR_LITERAL) { st = STYLE_LITERAL; p.ys.literal_count++; }
            else if (p.cur.kind == TOK_SCALAR_FOLDED) { st = STYLE_FOLDED; p.ys.folded_count++; }

            nid = types::alloc_yaml_node(p.ys, YAML_STR);
            if (nid >= 0) {
                p.ys.nodes[nid].text = { p.cur.pool_off, p.cur.pool_len };
                resolve_scalar_type(p.ys, nid, st, tag);
            }
            advance(p);
        }
    } else {
        nid = types::alloc_yaml_node(p.ys, YAML_NULL);
    }

    if (nid >= 0 && anchor.len > 0) {
        p.ys.nodes[nid].anchor = anchor;
        register_anchor(p.ys, anchor, nid);
    }
    return { nid, p.st };
}

fn int parse_block_seq(YamlParser* p, uint seq_indent) {
    int seq_id = types::alloc_yaml_node(p.ys, YAML_SEQ);
    if (seq_id < 0) return -1;

    bool first_entry = true;
    while (p.cur.kind == TOK_SEQ_DASH) {
        uint cur_col = (uint)(p.cur.start - find_line_start(p.src, p.cur.start));
        if (!first_entry) {
            if (p.cur.indent != seq_indent) break;
        } else {
            if (cur_col != seq_indent && p.cur.indent != seq_indent) break;
        }
        first_entry = false;

        uint dash_line = p.cur.line;
        uint saved_parent = p.block_parent_indent;
        p.block_parent_indent = seq_indent;
        advance(p);

        int elem_id = -1;
        if (p.cur.kind == TOK_EOF || p.cur.kind == TOK_DOC_START || p.cur.kind == TOK_DOC_END) {
            elem_id = types::alloc_yaml_node(p.ys, YAML_NULL);
        } else if (p.cur.line == dash_line) {
            // Compact nested sequence `- - x` or compact map `- k: v` at column > seq_indent
            if (p.cur.kind == TOK_SEQ_DASH) {
                uint inner_col = (uint)(p.cur.start - find_line_start(p.src, p.cur.start));
                elem_id = parse_block_seq(p, inner_col);
            } else {
                types::TokenState nxt = peek_next(p);
                if (is_scalar_tok(p.cur.kind) && nxt.tok.kind == TOK_MAP_COLON && nxt.tok.line == p.cur.line) {
                    // Compact block map inside sequence: entries on subsequent lines align to key column
                    uint key_col = (uint)(p.cur.start - find_line_start(p.src, p.cur.start));
                    elem_id = parse_block_map(p, key_col);
                } else {
                    types::ParseOutcome po = parse_block_node(p, p.cur.indent);
                    elem_id = po.node_id;
                }
            }
        } else if (p.cur.indent > seq_indent) {
            types::ParseOutcome po = parse_block_node(p, seq_indent + 1);
            elem_id = po.node_id;
        } else {
            elem_id = types::alloc_yaml_node(p.ys, YAML_NULL);
        }

        p.block_parent_indent = saved_parent;
        if (elem_id >= 0) types::append_child(p.ys, seq_id, elem_id);
    }
    return seq_id;
}

fn uint find_line_start(char* src, uint pos) @inline {
    uint i = pos;
    while (i > 0 && src[i - 1] != '\n' && src[i - 1] != '\r') i--;
    return i;
}

fn int parse_block_map(YamlParser* p, uint map_indent) {
    int map_id = types::alloc_yaml_node(p.ys, YAML_MAP);
    if (map_id < 0) return -1;

    // First entry may be compact (start col > indent if inside `- key: val`), so track expected column/indent
    bool first_entry = true;
    while (p.cur.kind != TOK_EOF && p.cur.kind != TOK_DOC_START && p.cur.kind != TOK_DOC_END) {
        uint cur_col = (uint)(p.cur.start - find_line_start(p.src, p.cur.start));
        if (!first_entry) {
            if (p.cur.indent != map_indent) break;
        } else {
            if (cur_col != map_indent && p.cur.indent != map_indent) break;
        }
        first_entry = false;

        types::StrRef kref = { 0, 0 };
        if (p.cur.kind == TOK_KEY_QMARK) {
            advance(p);
            if (is_scalar_tok(p.cur.kind)) {
                kref = { p.cur.pool_off, p.cur.pool_len };
                advance(p);
            }
        } else if (is_scalar_tok(p.cur.kind)) {
            types::TokenState nxt = peek_next(p);
            if (nxt.tok.kind != TOK_MAP_COLON || nxt.tok.line != p.cur.line) break;
            kref = { p.cur.pool_off, p.cur.pool_len };
            advance(p);
        } else {
            break;
        }

        if (p.cur.kind != TOK_MAP_COLON) break;
        uint colon_line = p.cur.line;
        uint saved_parent = p.block_parent_indent;
        p.block_parent_indent = map_indent;
        advance(p);

        int val_id = -1;
        if (p.cur.kind == TOK_EOF || p.cur.kind == TOK_DOC_START || p.cur.kind == TOK_DOC_END) {
            val_id = types::alloc_yaml_node(p.ys, YAML_NULL);
        } else if (p.cur.line == colon_line) {
            types::ParseOutcome po = parse_block_node(p, p.cur.indent);
            val_id = po.node_id;
        } else if (p.cur.indent > map_indent) {
            types::ParseOutcome po = parse_block_node(p, map_indent + 1);
            val_id = po.node_id;
        } else if (p.cur.indent == map_indent && p.cur.kind == TOK_SEQ_DASH) {
            // YAML allows sequence at same indentation as mapping key!
            val_id = parse_block_seq(p, map_indent);
        } else {
            val_id = types::alloc_yaml_node(p.ys, YAML_NULL);
        }

        p.block_parent_indent = saved_parent;
        if (val_id >= 0) {
            if (types::strref_eq_lit(p.ys, kref, "<<", 2)) {
                merge_map_into(p.ys, map_id, val_id);
            } else {
                map_put_child(p.ys, map_id, kref, val_id);
            }
        }
    }
    return map_id;
}

fn bool parse_yaml_stream(types::YamlStream* ys, char* src, uint len) {
    types::stream_reset(ys);
    YamlParser p = {
        .ys = ys,
        .src = src,
        .len = len,
        .st = { .pos = 0, .line = 1, .indent = 0, .at_line_start = true, .flow_depth = 0 },
        .block_parent_indent = 0,
    };
    advance(&p);

    while (p.cur.kind != TOK_EOF && ys.num_docs < types::MAX_DOCS) {
        if (p.cur.kind == TOK_DOC_START) {
            advance(&p);
        }
        if (p.cur.kind == TOK_DOC_END) {
            advance(&p);
            continue;
        }
        if (p.cur.kind == TOK_EOF) break;
        if (p.cur.kind == TOK_ERROR) return false;

        types::ParseOutcome doc_res = parse_block_node(&p, 0);
        if (doc_res.node_id < 0) return false;
        ys.doc_roots[ys.num_docs++] = doc_res.node_id;

        if (p.cur.kind == TOK_DOC_END) {
            advance(&p);
        }
    }
    return ys.num_docs > 0;
}

// Indirect AST visitor dispatch table (exercises Wasm reference-types call_indirect)
alias VisitFn = fn ulong(types::YamlStream*, int, ulong);

fn ulong fnv1a(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong visit_null_bool(types::YamlStream* ys, int nid, ulong h) {
    h = fnv1a(h, (ulong)ys.nodes[nid].kind);
    return fnv1a(h, ys.nodes[nid].bool_val ? 1 : 0);
}

fn ulong visit_num(types::YamlStream* ys, int nid, ulong h) {
    h = fnv1a(h, (ulong)ys.nodes[nid].kind);
    h = fnv1a(h, (ulong)ys.nodes[nid].int_val);
    return fnv1a(h, (ulong)(long)(ys.nodes[nid].float_val * 1000.0));
}

fn ulong visit_str(types::YamlStream* ys, int nid, ulong h) {
    types::StrRef sr = ys.nodes[nid].text;
    h = fnv1a(h, (ulong)ys.nodes[nid].style);
    h = fnv1a(h, sr.len);
    for (uint i = 0; i < sr.len; i++) {
        h = fnv1a(h, (ulong)ys.pool[sr.off + i]);
    }
    return h;
}

fn ulong visit_container(types::YamlStream* ys, int nid, ulong h) {
    h = fnv1a(h, (ulong)ys.nodes[nid].kind);
    h = fnv1a(h, ys.nodes[nid].child_count);
    int c = ys.nodes[nid].first_child;
    while (c >= 0) {
        if (ys.nodes[c].key.len > 0) {
            types::StrRef kr = ys.nodes[c].key;
            h = fnv1a(h, kr.len);
            for (uint i = 0; i < kr.len; i++) {
                h = fnv1a(h, (ulong)ys.pool[kr.off + i]);
            }
        }
        h = hash_yaml_node(ys, c, h);
        c = ys.nodes[c].next_sibling;
    }
    return h;
}

fn ulong hash_yaml_node(types::YamlStream* ys, int nid, ulong h) {
    if (nid < 0) return h;
    VisitFn[7] visitors = {
        &visit_null_bool,
        &visit_null_bool,
        &visit_num,
        &visit_num,
        &visit_str,
        &visit_container,
        &visit_container,
    };
    return visitors[(int)ys.nodes[nid].kind](ys, nid, h);
}
