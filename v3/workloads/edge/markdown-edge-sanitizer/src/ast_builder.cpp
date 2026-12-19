#include "sanitizer.hpp"
#include <string.h>

void StrBuf::init(uint32_t initial_cap) {
    cap = initial_cap < 256u ? 256u : initial_cap;
    data = (char *)glorp_malloc(cap);
    len = 0;
}

void StrBuf::append(const char *s, uint32_t n) {
    if (n == 0) return;
    if (len + n + 1u > cap) {
        uint32_t new_cap = cap * 2u;
        while (new_cap < len + n + 1u) new_cap *= 2u;
        data = (char *)glorp_realloc(data, new_cap);
        cap = new_cap;
    }
    memcpy(data + len, s, n);
    len += n;
    data[len] = '\0';
}

void StrBuf::append_cstr(const char *s) {
    if (!s) return;
    append(s, (uint32_t)strlen(s));
}

void StrBuf::append_char(char c) {
    append(&c, 1u);
}

uint32_t StrBuf::intern(const char *s, uint32_t n) {
    uint32_t off = len;
    append(s, n);
    return off;
}

void AstDoc::init(SanitizeStats *st, int32_t max_nesting) {
    node_cap = 512;
    nodes = (AstNode *)glorp_calloc((size_t)node_cap, sizeof(AstNode));
    node_count = 0;
    stack_top = 0;
    max_depth = max_nesting;
    depth_capped = false;
    stats = st;
    arena.init(4096u);
}

int32_t AstDoc::alloc_node(NodeKind k) {
    if (node_count >= node_cap) {
        int32_t new_cap = node_cap * 2;
        nodes = (AstNode *)glorp_realloc(nodes, (size_t)new_cap * sizeof(AstNode));
        memset(nodes + node_cap, 0, (size_t)(new_cap - node_cap) * sizeof(AstNode));
        node_cap = new_cap;
    }
    int32_t idx = node_count++;
    AstNode &nd = nodes[idx];
    nd.kind = k;
    nd.first_child = -1;
    nd.last_child = -1;
    nd.next_sibling = -1;
    if (stack_top > 0) {
        int32_t parent_idx = stack[stack_top - 1];
        AstNode &p = nodes[parent_idx];
        if (p.first_child < 0) {
            p.first_child = idx;
            p.last_child = idx;
        } else {
            nodes[p.last_child].next_sibling = idx;
            p.last_child = idx;
        }
    }
    return idx;
}

void AstDoc::push_container(int32_t idx) {
    if (stack_top < 64) {
        stack[stack_top++] = idx;
    }
}

void AstDoc::pop_container() {
    if (stack_top > 0) {
        stack_top--;
    }
}

static void intern_md_attr(const MD_ATTRIBUTE &attr, StrBuf &arena, uint32_t &off, uint32_t &len) {
    off = arena.len;
    if (!attr.text || attr.size == 0) {
        len = 0;
        return;
    }
    if (!attr.substr_offsets || !attr.substr_types) {
        arena.append(attr.text, attr.size);
        len = arena.len - off;
        return;
    }
    for (MD_SIZE i = 0; attr.substr_offsets[i] < attr.size; i++) {
        MD_OFFSET s0 = attr.substr_offsets[i];
        MD_OFFSET s1 = attr.substr_offsets[i + 1];
        if (attr.substr_types[i] == MD_TEXT_NULLCHAR) {
            arena.append("\xEF\xBF\xBD", 3u);
        } else {
            arena.append(attr.text + s0, s1 - s0);
        }
    }
    len = arena.len - off;
}

static int cb_enter_block(MD_BLOCKTYPE type, void *detail, void *userdata) {
    AstDoc *doc = (AstDoc *)userdata;
    if (md_guard_nesting(doc->stack_top, doc->max_depth) != 0) {
        doc->depth_capped = true;
        doc->stats->nesting_caps_triggered++;
        int32_t dummy = doc->alloc_node(NodeKind::DroppedUnsafe);
        doc->push_container(dummy);
        return 0;
    }

    NodeKind k = NodeKind::Paragraph;
    uint16_t flags = 0;
    uint32_t extra = 0;
    uint32_t attr_off = 0, attr_len = 0;

    switch (type) {
        case MD_BLOCK_DOC: k = NodeKind::Doc; break;
        case MD_BLOCK_QUOTE: k = NodeKind::BlockQuote; break;
        case MD_BLOCK_UL: {
            k = NodeKind::Ul;
            auto *d = (const MD_BLOCK_UL_DETAIL *)detail;
            if (d && d->is_tight) flags = 1;
            break;
        }
        case MD_BLOCK_OL: {
            k = NodeKind::Ol;
            auto *d = (const MD_BLOCK_OL_DETAIL *)detail;
            if (d) {
                extra = d->start;
                if (d->is_tight) flags = 1;
            }
            break;
        }
        case MD_BLOCK_LI: {
            k = NodeKind::Li;
            auto *d = (const MD_BLOCK_LI_DETAIL *)detail;
            if (d && d->is_task) {
                flags = 1u | ((d->task_mark == 'x' || d->task_mark == 'X') ? 2u : 0u);
            }
            break;
        }
        case MD_BLOCK_HR: k = NodeKind::Hr; break;
        case MD_BLOCK_H: {
            k = NodeKind::Heading;
            auto *d = (const MD_BLOCK_H_DETAIL *)detail;
            flags = d ? (uint16_t)d->level : 1u;
            break;
        }
        case MD_BLOCK_CODE: {
            k = NodeKind::CodeBlock;
            auto *d = (const MD_BLOCK_CODE_DETAIL *)detail;
            if (d && d->lang.size > 0) {
                intern_md_attr(d->lang, doc->arena, attr_off, attr_len);
            }
            break;
        }
        case MD_BLOCK_HTML: k = NodeKind::DroppedUnsafe; break;
        case MD_BLOCK_P: k = NodeKind::Paragraph; break;
        case MD_BLOCK_TABLE: k = NodeKind::Table; break;
        case MD_BLOCK_THEAD: k = NodeKind::Thead; break;
        case MD_BLOCK_TBODY: k = NodeKind::Tbody; break;
        case MD_BLOCK_TR: k = NodeKind::Tr; break;
        case MD_BLOCK_TH: {
            k = NodeKind::Th;
            auto *d = (const MD_BLOCK_TD_DETAIL *)detail;
            flags = d ? (uint16_t)d->align : 0u;
            break;
        }
        case MD_BLOCK_TD: {
            k = NodeKind::Td;
            auto *d = (const MD_BLOCK_TD_DETAIL *)detail;
            flags = d ? (uint16_t)d->align : 0u;
            break;
        }
    }

    int32_t idx = doc->alloc_node(k);
    doc->nodes[idx].flags = flags;
    doc->nodes[idx].extra = extra;
    doc->nodes[idx].attr_off = attr_off;
    doc->nodes[idx].attr_len = attr_len;
    doc->push_container(idx);
    doc->stats->blocks_built++;
    return 0;
}

static int cb_leave_block(MD_BLOCKTYPE type, void *detail, void *userdata) {
    (void)type;
    (void)detail;
    AstDoc *doc = (AstDoc *)userdata;
    doc->pop_container();
    return 0;
}

static int cb_enter_span(MD_SPANTYPE type, void *detail, void *userdata) {
    AstDoc *doc = (AstDoc *)userdata;
    if (md_guard_nesting(doc->stack_top, doc->max_depth) != 0) {
        doc->depth_capped = true;
        doc->stats->nesting_caps_triggered++;
        int32_t dummy = doc->alloc_node(NodeKind::DroppedUnsafe);
        doc->push_container(dummy);
        return 0;
    }

    NodeKind k = NodeKind::Em;
    uint16_t flags = 0;
    uint32_t attr_off = 0, attr_len = 0, title_off = 0, title_len = 0;

    switch (type) {
        case MD_SPAN_EM: k = NodeKind::Em; break;
        case MD_SPAN_STRONG: k = NodeKind::Strong; break;
        case MD_SPAN_DEL: k = NodeKind::Del; break;
        case MD_SPAN_CODE: k = NodeKind::CodeSpan; break;
        case MD_SPAN_A: {
            k = NodeKind::Link;
            auto *d = (const MD_SPAN_A_DETAIL *)detail;
            if (d) {
                intern_md_attr(d->href, doc->arena, attr_off, attr_len);
                intern_md_attr(d->title, doc->arena, title_off, title_len);
                flags = d->is_autolink ? 1u : 0u;
            }
            break;
        }
        case MD_SPAN_IMG: {
            k = NodeKind::Img;
            auto *d = (const MD_SPAN_IMG_DETAIL *)detail;
            if (d) {
                intern_md_attr(d->src, doc->arena, attr_off, attr_len);
                intern_md_attr(d->title, doc->arena, title_off, title_len);
            }
            break;
        }
        default: k = NodeKind::CodeSpan; break;
    }

    int32_t idx = doc->alloc_node(k);
    doc->nodes[idx].flags = flags;
    doc->nodes[idx].attr_off = attr_off;
    doc->nodes[idx].attr_len = attr_len;
    doc->nodes[idx].title_off = title_off;
    doc->nodes[idx].title_len = title_len;
    doc->push_container(idx);
    doc->stats->spans_built++;
    return 0;
}

static int cb_leave_span(MD_SPANTYPE type, void *detail, void *userdata) {
    (void)type;
    (void)detail;
    AstDoc *doc = (AstDoc *)userdata;
    doc->pop_container();
    return 0;
}

static int cb_text(MD_TEXTTYPE type, const MD_CHAR *text, MD_SIZE size, void *userdata) {
    AstDoc *doc = (AstDoc *)userdata;
    if (doc->stack_top > 0) {
        int32_t p = doc->stack[doc->stack_top - 1];
        if (doc->nodes[p].kind == NodeKind::DroppedUnsafe) {
            if (type == MD_TEXT_HTML && size > 0) {
                // Classify raw HTML risk via Wasm 3.0 exception guard
                int32_t risk = 1;
                if (size >= 7 && (memcmp(text, "<script", 7) == 0 || memcmp(text, "<iframe", 7) == 0)) {
                    risk = 2;
                }
                if (md_guard_raw_html(risk) != 0) {
                    doc->stats->unsafe_html_stripped++;
                }
            }
            return 0;
        }
    }

    if (type == MD_TEXT_HTML) {
        // Inline raw HTML: allowlist safe tags (<kbd>, <mark>, <sub>, <sup>, <br>, </kbd>, etc.), drop unsafe
        bool safe = false;
        if (size >= 4 && size <= 12) {
            if (memcmp(text, "<br>", 4) == 0 || memcmp(text, "<br/>", 5) == 0 ||
                memcmp(text, "<kbd>", 5) == 0 || memcmp(text, "</kbd>", 6) == 0 ||
                memcmp(text, "<mark>", 6) == 0 || memcmp(text, "</mark>", 7) == 0 ||
                memcmp(text, "<sub>", 5) == 0 || memcmp(text, "</sub>", 6) == 0 ||
                memcmp(text, "<sup>", 5) == 0 || memcmp(text, "</sup>", 6) == 0) {
                safe = true;
            }
        }
        if (!safe) {
            if (md_guard_raw_html(2) != 0) {
                doc->stats->unsafe_html_stripped++;
            }
            return 0;
        }
        int32_t idx = doc->alloc_node(NodeKind::Entity); // emit allowlisted inline tag verbatim
        doc->nodes[idx].text_off = doc->arena.intern(text, size);
        doc->nodes[idx].text_len = size;
        return 0;
    }

    NodeKind k = NodeKind::Text;
    if (type == MD_TEXT_BR) k = NodeKind::Br;
    else if (type == MD_TEXT_SOFTBR) k = NodeKind::SoftBr;
    else if (type == MD_TEXT_ENTITY) k = NodeKind::Entity;
    else if (type == MD_TEXT_NULLCHAR) {
        int32_t idx = doc->alloc_node(NodeKind::Text);
        doc->nodes[idx].text_off = doc->arena.intern("\xEF\xBF\xBD", 3u);
        doc->nodes[idx].text_len = 3u;
        return 0;
    }

    int32_t idx = doc->alloc_node(k);
    if (size > 0) {
        doc->nodes[idx].text_off = doc->arena.intern(text, size);
        doc->nodes[idx].text_len = size;
    }
    return 0;
}

bool parse_markdown_to_ast(const char *md, size_t len, AstDoc &doc, int32_t max_depth) {
    doc.init(doc.stats, max_depth);
    MD_PARSER parser{};
    parser.abi_version = 0;
    parser.flags = MD_DIALECT_GITHUB | MD_FLAG_NOHTMLBLOCKS;
    parser.enter_block = cb_enter_block;
    parser.leave_block = cb_leave_block;
    parser.enter_span = cb_enter_span;
    parser.leave_span = cb_leave_span;
    parser.text = cb_text;
    parser.debug_log = nullptr;
    parser.syntax = nullptr;

    int rc = md_parse(md, (MD_SIZE)len, &parser, &doc);
    if (rc == 0) {
        doc.stats->docs_parsed++;
        return true;
    }
    return false;
}
