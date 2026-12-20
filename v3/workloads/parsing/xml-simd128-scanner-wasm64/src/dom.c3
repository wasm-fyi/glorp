module dom;

extern fn uint xml_simd_scan_structural(char* src, uint len, uint* out_pos, char* out_ch, uint max_hits);
extern fn uint xml_simd_has_amp(char* src, uint len);
extern fn void xml_bulk_copy(char* dst, char* src, uint len);

const uint MAX_STRUCT_HITS = 2048;
const uint MAX_NODES = 512;
const uint MAX_ATTRS = 1024;
const uint DECODED_POOL_CAP = 16384;

const char NODE_DOCUMENT = 0;
const char NODE_ELEMENT  = 1;
const char NODE_TEXT     = 2;
const char NODE_CDATA    = 3;
const char NODE_COMMENT  = 4;
const char NODE_PI       = 5;

struct Slice {
    char* ptr;
    uint len;
}

struct XmlAttr {
    Slice name;
    Slice value;
}

struct XmlNode {
    char kind;
    Slice name;
    Slice text;
    int parent;
    int first_child;
    int last_child;
    int next_sibling;
    uint first_attr;
    uint attr_count;
}

struct XmlDoc {
    uint[MAX_STRUCT_HITS] struct_pos;
    char[MAX_STRUCT_HITS] struct_ch;
    uint struct_count;

    XmlNode[MAX_NODES] nodes;
    uint num_nodes;

    XmlAttr[MAX_ATTRS] attrs;
    uint num_attrs;

    char[DECODED_POOL_CAP] decoded_pool;
    uint decoded_len;

    uint entity_decodes;
    uint zero_copy_slices;
    int root_elem;
}

fn bool is_ws(char c) @inline {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

fn bool is_name_char(char c) @inline {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '-' || c == ':' || c == '.';
}

fn bool slice_eq_str(Slice s, char* lit, uint lit_len) {
    if (s.len != lit_len) return false;
    for (uint i = 0; i < lit_len; i++) {
        if (s.ptr[i] != lit[i]) return false;
    }
    return true;
}

fn bool slices_eq(Slice a, Slice b) {
    if (a.len != b.len) return false;
    for (uint i = 0; i < a.len; i++) {
        if (a.ptr[i] != b.ptr[i]) return false;
    }
    return true;
}

fn int alloc_node(XmlDoc* doc, char kind, int parent) {
    if (doc.num_nodes >= MAX_NODES) return -1;
    int id = (int)doc.num_nodes++;
    doc.nodes[id] = {
        .kind = kind,
        .name = { null, 0 },
        .text = { null, 0 },
        .parent = parent,
        .first_child = -1,
        .last_child = -1,
        .next_sibling = -1,
        .first_attr = 0,
        .attr_count = 0,
    };
    if (parent >= 0) {
        if (doc.nodes[parent].first_child < 0) {
            doc.nodes[parent].first_child = id;
        } else {
            int last = doc.nodes[parent].last_child;
            doc.nodes[last].next_sibling = id;
        }
        doc.nodes[parent].last_child = id;
    }
    return id;
}

fn Slice decode_entities_slice(XmlDoc* doc, char* src, uint len) {
    if (len == 0) return { src, 0 };
    if (xml_simd_has_amp(src, len) == 0) {
        doc.zero_copy_slices++;
        return { src, len };
    }
    if (doc.decoded_len + len + 4 > DECODED_POOL_CAP) {
        return { src, len };
    }
    uint out_start = doc.decoded_len;
    uint out_pos = out_start;
    uint i = 0;
    while (i < len) {
        if (src[i] == '&') {
            uint semi = i + 1;
            while (semi < len && semi < i + 12 && src[semi] != ';') semi++;
            if (semi < len && src[semi] == ';') {
                uint elen = semi - (i + 1);
                char* eptr = src + i + 1;
                if (elen == 3 && eptr[0] == 'a' && eptr[1] == 'm' && eptr[2] == 'p') {
                    doc.decoded_pool[out_pos++] = '&';
                    doc.entity_decodes++;
                    i = semi + 1;
                    continue;
                } else if (elen == 2 && eptr[0] == 'l' && eptr[1] == 't') {
                    doc.decoded_pool[out_pos++] = '<';
                    doc.entity_decodes++;
                    i = semi + 1;
                    continue;
                } else if (elen == 2 && eptr[0] == 'g' && eptr[1] == 't') {
                    doc.decoded_pool[out_pos++] = '>';
                    doc.entity_decodes++;
                    i = semi + 1;
                    continue;
                } else if (elen == 4 && eptr[0] == 'q' && eptr[1] == 'u' && eptr[2] == 'o' && eptr[3] == 't') {
                    doc.decoded_pool[out_pos++] = '"';
                    doc.entity_decodes++;
                    i = semi + 1;
                    continue;
                } else if (elen == 4 && eptr[0] == 'a' && eptr[1] == 'p' && eptr[2] == 'o' && eptr[3] == 's') {
                    doc.decoded_pool[out_pos++] = '\'';
                    doc.entity_decodes++;
                    i = semi + 1;
                    continue;
                } else if (elen >= 2 && eptr[0] == '#') {
                    uint cp = 0;
                    bool valid_num = true;
                    if (eptr[1] == 'x' || eptr[1] == 'X') {
                        if (elen < 3) valid_num = false;
                        for (uint k = 2; k < elen && valid_num; k++) {
                            char c = eptr[k];
                            cp <<= 4;
                            if (c >= '0' && c <= '9') { cp |= (uint)(c - '0'); }
                            else if (c >= 'a' && c <= 'f') { cp |= (uint)(c - 'a' + 10); }
                            else if (c >= 'A' && c <= 'F') { cp |= (uint)(c - 'A' + 10); }
                            else { valid_num = false; }
                        }
                    } else {
                        for (uint k = 1; k < elen && valid_num; k++) {
                            char c = eptr[k];
                            if (c >= '0' && c <= '9') { cp = cp * 10 + (uint)(c - '0'); }
                            else { valid_num = false; }
                        }
                    }
                    if (valid_num && cp > 0 && cp <= 0x10FFFF) {
                        if (cp < 0x80) {
                            doc.decoded_pool[out_pos++] = (char)cp;
                        } else if (cp < 0x800) {
                            doc.decoded_pool[out_pos++] = (char)(0xC0 | (cp >> 6));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | (cp & 0x3F));
                        } else if (cp < 0x10000) {
                            doc.decoded_pool[out_pos++] = (char)(0xE0 | (cp >> 12));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | ((cp >> 6) & 0x3F));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | (cp & 0x3F));
                        } else {
                            doc.decoded_pool[out_pos++] = (char)(0xF0 | (cp >> 18));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | ((cp >> 12) & 0x3F));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | ((cp >> 6) & 0x3F));
                            doc.decoded_pool[out_pos++] = (char)(0x80 | (cp & 0x3F));
                        }
                        doc.entity_decodes++;
                        i = semi + 1;
                        continue;
                    }
                }
            }
        }
        // Bulk-copy contiguous non-'&' run using bulk-memory copy when >= 8 bytes
        uint run = 1;
        while (i + run < len && src[i + run] != '&') run++;
        if (run >= 8) {
            xml_bulk_copy(&doc.decoded_pool[out_pos], src + i, run);
            out_pos += run;
            i += run;
        } else {
            doc.decoded_pool[out_pos++] = src[i++];
        }
    }
    doc.decoded_len = out_pos;
    return { &doc.decoded_pool[out_start], out_pos - out_start };
}

fn int find_next_struct(XmlDoc* doc, uint idx, uint min_pos, char target_ch) {
    while (idx < doc.struct_count) {
        if (doc.struct_pos[idx] >= min_pos && doc.struct_ch[idx] == target_ch) {
            return (int)idx;
        }
        idx++;
    }
    return -1;
}

fn bool parse_xml(XmlDoc* doc, char* src, uint len) {
    doc.num_nodes = 0;
    doc.num_attrs = 0;
    doc.decoded_len = 0;
    doc.entity_decodes = 0;
    doc.zero_copy_slices = 0;
    doc.root_elem = -1;

    doc.struct_count = xml_simd_scan_structural(
        src, len, &doc.struct_pos[0], &doc.struct_ch[0], MAX_STRUCT_HITS
    );

    int cur_parent = alloc_node(doc, NODE_DOCUMENT, -1);
    uint cursor = 0;
    uint si = 0;

    while (si < doc.struct_count) {
        // Advance structural cursor to next '<' at or after `cursor`
        while (si < doc.struct_count && (doc.struct_pos[si] < cursor || doc.struct_ch[si] != '<')) {
            si++;
        }
        if (si >= doc.struct_count) break;

        uint lt_pos = doc.struct_pos[si];
        // Emit text node between cursor and lt_pos if non-whitespace
        if (lt_pos > cursor) {
            bool all_ws = true;
            for (uint k = cursor; k < lt_pos; k++) {
                if (!is_ws(src[k])) {
                    all_ws = false;
                    break;
                }
            }
            if (!all_ws) {
                int tid = alloc_node(doc, NODE_TEXT, cur_parent);
                if (tid < 0) return false;
                doc.nodes[tid].text = decode_entities_slice(doc, src + cursor, lt_pos - cursor);
            }
        }

        if (lt_pos + 1 >= len) return false;

        // 1. Comment: <!-- ... -->
        if (lt_pos + 3 < len && src[lt_pos + 1] == '!' && src[lt_pos + 2] == '-' && src[lt_pos + 3] == '-') {
            uint p = lt_pos + 4;
            bool closed = false;
            while (p + 2 < len) {
                if (src[p] == '-' && src[p + 1] == '-' && src[p + 2] == '>') {
                    int cid = alloc_node(doc, NODE_COMMENT, cur_parent);
                    if (cid < 0) return false;
                    doc.nodes[cid].text = { src + lt_pos + 4, p - (lt_pos + 4) };
                    cursor = p + 3;
                    closed = true;
                    break;
                }
                p++;
            }
            if (!closed) return false;
            continue;
        }

        // 2. CDATA: <![CDATA[ ... ]]>
        if (lt_pos + 9 < len && src[lt_pos + 1] == '!' && src[lt_pos + 2] == '[' &&
            src[lt_pos + 3] == 'C' && src[lt_pos + 4] == 'D' && src[lt_pos + 5] == 'A' &&
            src[lt_pos + 6] == 'T' && src[lt_pos + 7] == 'A' && src[lt_pos + 8] == '[') {
            uint p = lt_pos + 9;
            bool closed = false;
            while (p + 2 < len) {
                if (src[p] == ']' && src[p + 1] == ']' && src[p + 2] == '>') {
                    int cdid = alloc_node(doc, NODE_CDATA, cur_parent);
                    if (cdid < 0) return false;
                    doc.nodes[cdid].text = { src + lt_pos + 9, p - (lt_pos + 9) };
                    doc.zero_copy_slices++;
                    cursor = p + 3;
                    closed = true;
                    break;
                }
                p++;
            }
            if (!closed) return false;
            continue;
        }

        // 3. Processing instruction: <? ... ?>
        if (src[lt_pos + 1] == '?') {
            int gt_idx = find_next_struct(doc, si + 1, lt_pos + 2, '>');
            if (gt_idx < 0) return false;
            uint gt_pos = doc.struct_pos[gt_idx];
            if (src[gt_pos - 1] != '?') return false;
            int pi = alloc_node(doc, NODE_PI, cur_parent);
            if (pi < 0) return false;
            doc.nodes[pi].text = { src + lt_pos + 2, gt_pos - (lt_pos + 3) };
            cursor = gt_pos + 1;
            si = (uint)gt_idx + 1;
            continue;
        }

        // 4. End tag: </tag>
        if (src[lt_pos + 1] == '/') {
            int gt_idx = find_next_struct(doc, si + 1, lt_pos + 2, '>');
            if (gt_idx < 0) return false;
            uint gt_pos = doc.struct_pos[gt_idx];
            uint nstart = lt_pos + 2;
            uint nend = nstart;
            while (nend < gt_pos && is_name_char(src[nend])) nend++;
            Slice end_name = { src + nstart, nend - nstart };
            if (cur_parent <= 0 || !slices_eq(doc.nodes[cur_parent].name, end_name)) {
                return false;
            }
            cur_parent = doc.nodes[cur_parent].parent;
            cursor = gt_pos + 1;
            si = (uint)gt_idx + 1;
            continue;
        }

        // 5. Start or self-closing tag: <tag attr="val" ... [/]>
        int gt_idx = find_next_struct(doc, si + 1, lt_pos + 1, '>');
        if (gt_idx < 0) return false;
        uint gt_pos = doc.struct_pos[gt_idx];
        // Note: attributes might contain '>' inside quotes? Handle cleanly if needed, here scan within tag
        uint p = lt_pos + 1;
        uint nstart = p;
        while (p < gt_pos && is_name_char(src[p])) p++;
        if (p == nstart) return false;

        int elem = alloc_node(doc, NODE_ELEMENT, cur_parent);
        if (elem < 0) return false;
        doc.nodes[elem].name = { src + nstart, p - nstart };
        doc.zero_copy_slices++;
        if (cur_parent == 0 && doc.root_elem < 0) doc.root_elem = elem;

        bool self_close = (gt_pos > lt_pos + 1 && src[gt_pos - 1] == '/');
        uint attr_limit = self_close ? gt_pos - 1 : gt_pos;
        doc.nodes[elem].first_attr = doc.num_attrs;

        while (p < attr_limit) {
            while (p < attr_limit && is_ws(src[p])) p++;
            if (p >= attr_limit) break;
            uint ak_start = p;
            while (p < attr_limit && is_name_char(src[p])) p++;
            if (p == ak_start) break;
            uint ak_len = p - ak_start;
            while (p < attr_limit && is_ws(src[p])) p++;
            if (p >= attr_limit || src[p] != '=') return false;
            p++;
            while (p < attr_limit && is_ws(src[p])) p++;
            if (p >= attr_limit || (src[p] != '"' && src[p] != '\'')) return false;
            char q = src[p++];
            uint av_start = p;
            while (p < attr_limit && src[p] != q) p++;
            if (p >= attr_limit) return false;
            uint av_len = p - av_start;
            p++;
            if (doc.num_attrs < MAX_ATTRS) {
                doc.attrs[doc.num_attrs++] = {
                    .name = { src + ak_start, ak_len },
                    .value = decode_entities_slice(doc, src + av_start, av_len),
                };
                doc.nodes[elem].attr_count++;
            }
        }

        if (!self_close) {
            cur_parent = elem;
        }
        cursor = gt_pos + 1;
        si = (uint)gt_idx + 1;
    }

    return cur_parent == 0;
}
