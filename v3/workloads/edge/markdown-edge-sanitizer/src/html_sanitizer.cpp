#include "sanitizer.hpp"
#include <string.h>

static inline char ascii_lower(char c) {
    return (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;
}

static void append_escaped_html(StrBuf &out, const char *s, uint32_t len, bool is_attr) {
    for (uint32_t i = 0; i < len; i++) {
        char c = s[i];
        switch (c) {
            case '&': out.append_cstr("&amp;"); break;
            case '<': out.append_cstr("&lt;"); break;
            case '>': out.append_cstr("&gt;"); break;
            case '"': out.append_cstr("&quot;"); break;
            case '\'':
                if (is_attr) out.append_cstr("&#39;");
                else out.append_char(c);
                break;
            default: out.append_char(c); break;
        }
    }
}

static bool eq_ci(const char *a, uint32_t alen, const char *b) {
    uint32_t blen = (uint32_t)strlen(b);
    if (alen != blen) return false;
    for (uint32_t i = 0; i < alen; i++) {
        if (ascii_lower(a[i]) != ascii_lower(b[i])) return false;
    }
    return true;
}

// Strict URL allowlist check decoding numeric entities/whitespace obfuscation before inspecting scheme.
static int32_t classify_url(const char *raw, uint32_t raw_len, bool is_img) {
    if (!raw || raw_len == 0) return 1; // empty unsafe
    char norm[128];
    uint32_t nlen = 0;
    uint32_t i = 0;
    while (i < raw_len && (raw[i] == ' ' || raw[i] == '\t' || raw[i] == '\r' || raw[i] == '\n')) {
        i++;
    }
    for (; i < raw_len && nlen < sizeof(norm) - 1; i++) {
        unsigned char c = (unsigned char)raw[i];
        if (c <= 0x20 || c == 0x7f) continue; // strip control/whitespace obfuscation
        if (c == '&' && i + 3 < raw_len && raw[i + 1] == '#') {
            // Decode &#NNN; or &#xHHH; for scheme evasion checks like &#106;avascript:
            uint32_t val = 0;
            uint32_t j = i + 2;
            bool hex = (raw[j] == 'x' || raw[j] == 'X');
            if (hex) j++;
            bool ok = false;
            while (j < raw_len && raw[j] != ';' && j - i < 10) {
                char d = raw[j];
                if (hex) {
                    if (d >= '0' && d <= '9') { val = val * 16 + (uint32_t)(d - '0'); ok = true; }
                    else if (d >= 'a' && d <= 'f') { val = val * 16 + (uint32_t)(d - 'a' + 10); ok = true; }
                    else if (d >= 'A' && d <= 'F') { val = val * 16 + (uint32_t)(d - 'A' + 10); ok = true; }
                    else { ok = false; break; }
                } else {
                    if (d >= '0' && d <= '9') { val = val * 10 + (uint32_t)(d - '0'); ok = true; }
                    else { ok = false; break; }
                }
                j++;
            }
            if (ok && j < raw_len && raw[j] == ';') {
                if (val > 0x20 && val < 0x7f) {
                    norm[nlen++] = ascii_lower((char)val);
                }
                i = j;
                continue;
            }
        }
        norm[nlen++] = ascii_lower((char)c);
    }
    norm[nlen] = '\0';
    if (nlen == 0) return 1;

    // Relative URLs (#fragment, /path, ./path, ../path) without scheme colon are safe
    int32_t colon = -1;
    for (uint32_t k = 0; k < nlen; k++) {
        char ch = norm[k];
        if (ch == '/' || ch == '?' || ch == '#') break;
        if (ch == ':') {
            colon = (int32_t)k;
            break;
        }
    }
    if (colon < 0) return 0; // relative path

    if (eq_ci(norm, (uint32_t)colon, "https") || eq_ci(norm, (uint32_t)colon, "http")) {
        return 0;
    }
    if (!is_img && eq_ci(norm, (uint32_t)colon, "mailto")) {
        return 0;
    }
    if (is_img && eq_ci(norm, (uint32_t)colon, "data")) {
        // Only allow raster image data URIs (never data:text/html or data:image/svg+xml)
        const char *rest = norm + colon + 1;
        if (strncmp(rest, "image/png;", 10) == 0 ||
            strncmp(rest, "image/jpeg;", 11) == 0 ||
            strncmp(rest, "image/webp;", 11) == 0) {
            return 0;
        }
        return 2; // dangerous data: URI
    }
    return 3; // javascript:, vbscript:, file:, etc.
}

static void render_node(const AstDoc &doc, int32_t idx, StrBuf &out, SanitizeStats &stats);

static void render_children_tail(const AstDoc &doc, int32_t child, StrBuf &out, SanitizeStats &stats) {
    if (child < 0) return;
    render_node(doc, child, out, stats);
    int32_t next = doc.nodes[child].next_sibling;
    if (next < 0) return;
    __attribute__((musttail)) return render_children_tail(doc, next, out, stats);
}

static void render_alt_text(const AstDoc &doc, int32_t idx, StrBuf &out) {
    const AstNode &nd = doc.nodes[idx];
    if (nd.kind == NodeKind::Text || nd.kind == NodeKind::Entity) {
        append_escaped_html(out, doc.arena.data + nd.text_off, nd.text_len, true);
    }
    int32_t c = nd.first_child;
    while (c >= 0) {
        render_alt_text(doc, c, out);
        c = doc.nodes[c].next_sibling;
    }
}

static void emit_align_attr(uint16_t align, StrBuf &out) {
    switch ((MD_ALIGN)align) {
        case MD_ALIGN_LEFT: out.append_cstr(" align=\"left\""); break;
        case MD_ALIGN_CENTER: out.append_cstr(" align=\"center\""); break;
        case MD_ALIGN_RIGHT: out.append_cstr(" align=\"right\""); break;
        default: break;
    }
}

static void render_node(const AstDoc &doc, int32_t idx, StrBuf &out, SanitizeStats &stats) {
    const AstNode &nd = doc.nodes[idx];
    switch (nd.kind) {
        case NodeKind::Doc:
            render_children_tail(doc, nd.first_child, out, stats);
            break;
        case NodeKind::Heading: {
            uint16_t lvl = nd.flags < 1 ? 1 : (nd.flags > 6 ? 6 : nd.flags);
            out.append_cstr("<h");
            out.append_char((char)('0' + lvl));
            out.append_char('>');
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</h");
            out.append_char((char)('0' + lvl));
            out.append_cstr(">\n");
            break;
        }
        case NodeKind::Paragraph:
            out.append_cstr("<p>");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</p>\n");
            break;
        case NodeKind::BlockQuote:
            out.append_cstr("<blockquote>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</blockquote>\n");
            break;
        case NodeKind::Ul:
            out.append_cstr("<ul>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</ul>\n");
            break;
        case NodeKind::Ol:
            out.append_cstr("<ol>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</ol>\n");
            break;
        case NodeKind::Li:
            out.append_cstr("<li>");
            if (nd.flags & 1u) {
                if (nd.flags & 2u) {
                    out.append_cstr("<input type=\"checkbox\" disabled checked> ");
                } else {
                    out.append_cstr("<input type=\"checkbox\" disabled> ");
                }
            }
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</li>\n");
            break;
        case NodeKind::Hr:
            out.append_cstr("<hr>\n");
            break;
        case NodeKind::CodeBlock: {
            stats.code_blocks_rendered++;
            out.append_cstr("<pre><code");
            if (nd.attr_len > 0) {
                // Allowlist alphanumeric/+/-/_ language tag
                bool ok = nd.attr_len <= 32;
                const char *lang = doc.arena.data + nd.attr_off;
                for (uint32_t i = 0; i < nd.attr_len && ok; i++) {
                    char c = lang[i];
                    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                          (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '+')) {
                        ok = false;
                    }
                }
                if (ok) {
                    out.append_cstr(" class=\"language-");
                    out.append(lang, nd.attr_len);
                    out.append_char('"');
                }
            }
            out.append_char('>');
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</code></pre>\n");
            break;
        }
        case NodeKind::Table:
            stats.tables_rendered++;
            out.append_cstr("<table>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</table>\n");
            break;
        case NodeKind::Thead:
            out.append_cstr("<thead>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</thead>\n");
            break;
        case NodeKind::Tbody:
            out.append_cstr("<tbody>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</tbody>\n");
            break;
        case NodeKind::Tr:
            out.append_cstr("<tr>\n");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</tr>\n");
            break;
        case NodeKind::Th:
            out.append_cstr("<th");
            emit_align_attr(nd.flags, out);
            out.append_char('>');
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</th>\n");
            break;
        case NodeKind::Td:
            out.append_cstr("<td");
            emit_align_attr(nd.flags, out);
            out.append_char('>');
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</td>\n");
            break;
        case NodeKind::Em:
            out.append_cstr("<em>");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</em>");
            break;
        case NodeKind::Strong:
            out.append_cstr("<strong>");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</strong>");
            break;
        case NodeKind::Del:
            out.append_cstr("<del>");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</del>");
            break;
        case NodeKind::CodeSpan:
            out.append_cstr("<code>");
            render_children_tail(doc, nd.first_child, out, stats);
            out.append_cstr("</code>");
            break;
        case NodeKind::Link: {
            const char *href = doc.arena.data + nd.attr_off;
            int32_t scheme_code = classify_url(href, nd.attr_len, false);
            if (md_guard_url_scheme(scheme_code) != 0) {
                stats.unsafe_urls_blocked++;
                out.append_cstr("<span class=\"sanitized-link\">");
                render_children_tail(doc, nd.first_child, out, stats);
                out.append_cstr("</span>");
            } else {
                stats.links_rendered++;
                out.append_cstr("<a href=\"");
                append_escaped_html(out, href, nd.attr_len, true);
                out.append_cstr("\" rel=\"noopener noreferrer nofollow\">");
                render_children_tail(doc, nd.first_child, out, stats);
                out.append_cstr("</a>");
            }
            break;
        }
        case NodeKind::Img: {
            const char *src = doc.arena.data + nd.attr_off;
            int32_t scheme_code = classify_url(src, nd.attr_len, true);
            if (md_guard_url_scheme(scheme_code) != 0) {
                stats.unsafe_urls_blocked++;
                out.append_cstr("[blocked-image]");
            } else {
                stats.images_rendered++;
                out.append_cstr("<img src=\"");
                append_escaped_html(out, src, nd.attr_len, true);
                out.append_cstr("\" alt=\"");
                render_alt_text(doc, idx, out);
                out.append_cstr("\" loading=\"lazy\">");
            }
            break;
        }
        case NodeKind::Text:
            append_escaped_html(out, doc.arena.data + nd.text_off, nd.text_len, false);
            break;
        case NodeKind::Entity:
            out.append(doc.arena.data + nd.text_off, nd.text_len);
            break;
        case NodeKind::Br:
            out.append_cstr("<br>\n");
            break;
        case NodeKind::SoftBr:
            out.append_char('\n');
            break;
        case NodeKind::DroppedUnsafe:
            break;
    }
}

void render_sanitized_html(const AstDoc &doc, StrBuf &out, SanitizeStats &stats) {
    if (doc.node_count > 0) {
        render_node(doc, 0, out, stats);
    }
}

uint64_t hash_ast_summary(const AstDoc &doc) {
    if (doc.node_count <= 0) return 0;
    uint32_t *packed = (uint32_t *)glorp_malloc((size_t)doc.node_count * sizeof(uint32_t));
    for (int32_t i = 0; i < doc.node_count; i++) {
        const AstNode &n = doc.nodes[i];
        packed[i] = ((uint32_t)n.kind << 16) ^ ((uint32_t)n.flags << 8) ^ n.text_len ^ (n.attr_len << 4);
    }
    return md_tail_walk_hash(packed, 0, doc.node_count, 14695981039346656037ULL);
}
