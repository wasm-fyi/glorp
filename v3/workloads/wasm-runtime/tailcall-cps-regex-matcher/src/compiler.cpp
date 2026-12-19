#include "cps_regex.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace {

static constexpr uint32_t MAX_NODES = 1024;
static constexpr uint32_t MAX_CLASSES = 128;

struct Parser {
    const char *pat;
    uint32_t pos;
    uint32_t len;
    Node *nodes;
    uint32_t num_nodes;
    CharClass *classes;
    uint32_t num_classes;
    uint32_t num_groups;
    bool error;

    uint32_t alloc_node(NodeKind kind) {
        if (num_nodes >= MAX_NODES) {
            error = true;
            return 0;
        }
        uint32_t id = num_nodes++;
        memset(&nodes[id], 0, sizeof(Node));
        nodes[id].kind = kind;
        nodes[id].left = NO_ID;
        nodes[id].right = NO_ID;
        return id;
    }

    uint32_t alloc_class(CharClass cc) {
        if (num_classes >= MAX_CLASSES) {
            error = true;
            return 0;
        }
        uint32_t id = num_classes++;
        classes[id] = cc;
        return id;
    }

    static inline void cc_set(CharClass &cc, uint8_t c) {
        cc.bits[c >> 6] |= (1ULL << (c & 63));
    }

    static inline void cc_set_range(CharClass &cc, uint8_t lo, uint8_t hi) {
        for (uint32_t c = lo; c <= hi; ++c) {
            cc_set(cc, static_cast<uint8_t>(c));
        }
    }

    static CharClass cc_shorthand(char code) {
        CharClass cc{};
        bool invert = false;
        switch (code) {
            case 'D': invert = true; [[fallthrough]];
            case 'd':
                cc_set_range(cc, '0', '9');
                break;
            case 'W': invert = true; [[fallthrough]];
            case 'w':
                cc_set_range(cc, '0', '9');
                cc_set_range(cc, 'A', 'Z');
                cc_set_range(cc, 'a', 'z');
                cc_set(cc, '_');
                break;
            case 'S': invert = true; [[fallthrough]];
            case 's':
                cc_set(cc, ' ');
                cc_set(cc, '\t');
                cc_set(cc, '\n');
                cc_set(cc, '\r');
                break;
            default:
                cc_set(cc, static_cast<uint8_t>(code));
                break;
        }
        if (invert) {
            for (int i = 0; i < 4; ++i) cc.bits[i] = ~cc.bits[i];
        }
        return cc;
    }

    uint32_t make_seq(uint32_t a, uint32_t b) {
        if (a == NO_ID) return b;
        if (b == NO_ID) return a;
        uint32_t id = alloc_node(NODE_SEQ);
        nodes[id].left = a;
        nodes[id].right = b;
        return id;
    }

    uint32_t parse_alt() {
        uint32_t left = parse_seq();
        while (pos < len && pat[pos] == '|') {
            ++pos;
            uint32_t right = parse_seq();
            uint32_t alt = alloc_node(NODE_ALT);
            nodes[alt].left = left;
            nodes[alt].right = right;
            left = alt;
        }
        return left;
    }

    uint32_t parse_seq() {
        uint32_t seq = NO_ID;
        while (pos < len && pat[pos] != '|' && pat[pos] != ')') {
            uint32_t atom = parse_quantified();
            seq = make_seq(seq, atom);
        }
        if (seq == NO_ID) {
            return alloc_node(NODE_EMPTY);
        }
        return seq;
    }

    uint32_t parse_uint() {
        uint32_t v = 0;
        while (pos < len && pat[pos] >= '0' && pat[pos] <= '9') {
            v = v * 10u + static_cast<uint32_t>(pat[pos] - '0');
            ++pos;
        }
        return v;
    }

    uint32_t parse_quantified() {
        uint32_t atom = parse_atom();
        while (pos < len) {
            char c = pat[pos];
            if (c == '*' || c == '+' || c == '?' || c == '{') {
                uint32_t min_r = 0;
                uint32_t max_r = 0xFFFFFFFFu;
                if (c == '*') {
                    ++pos;
                    min_r = 0;
                    max_r = 0xFFFFFFFFu;
                } else if (c == '+') {
                    ++pos;
                    min_r = 1;
                    max_r = 0xFFFFFFFFu;
                } else if (c == '?') {
                    ++pos;
                    min_r = 0;
                    max_r = 1;
                } else {
                    ++pos; // '{'
                    min_r = parse_uint();
                    if (pos < len && pat[pos] == ',') {
                        ++pos;
                        if (pos < len && pat[pos] == '}') {
                            max_r = 0xFFFFFFFFu;
                        } else {
                            max_r = parse_uint();
                        }
                    } else {
                        max_r = min_r;
                    }
                    if (pos < len && pat[pos] == '}') ++pos;
                }
                bool lazy = false;
                if (pos < len && pat[pos] == '?') {
                    lazy = true;
                    ++pos;
                }
                uint32_t rep = alloc_node(lazy ? NODE_LAZY_REPEAT : NODE_REPEAT);
                nodes[rep].left = atom;
                nodes[rep].min_rep = min_r;
                nodes[rep].max_rep = max_r;
                atom = rep;
            } else {
                break;
            }
        }
        return atom;
    }

    uint32_t parse_char_class() {
        ++pos; // '['
        bool negate = false;
        if (pos < len && pat[pos] == '^') {
            negate = true;
            ++pos;
        }
        CharClass cc{};
        bool first = true;
        while (pos < len && (first || pat[pos] != ']')) {
            first = false;
            uint8_t ch = 0;
            if (pat[pos] == '\\' && pos + 1 < len) {
                ++pos;
                char esc = pat[pos++];
                if (esc == 'd' || esc == 'D' || esc == 'w' || esc == 'W' || esc == 's' || esc == 'S') {
                    CharClass sh = cc_shorthand(esc);
                    for (int i = 0; i < 4; ++i) cc.bits[i] |= sh.bits[i];
                    continue;
                } else if (esc == 'n') {
                    ch = '\n';
                } else if (esc == 't') {
                    ch = '\t';
                } else {
                    ch = static_cast<uint8_t>(esc);
                }
            } else {
                ch = static_cast<uint8_t>(pat[pos++]);
            }

            if (pos + 1 < len && pat[pos] == '-' && pat[pos + 1] != ']') {
                ++pos; // '-'
                uint8_t hi = static_cast<uint8_t>(pat[pos++]);
                if (ch <= hi) {
                    cc_set_range(cc, ch, hi);
                }
            } else {
                cc_set(cc, ch);
            }
        }
        if (pos < len && pat[pos] == ']') ++pos;
        if (negate) {
            for (int i = 0; i < 4; ++i) cc.bits[i] = ~cc.bits[i];
        }
        uint32_t cid = alloc_class(cc);
        uint32_t n = alloc_node(NODE_CLASS);
        nodes[n].left = cid;
        return n;
    }

    uint32_t parse_atom() {
        if (pos >= len) return alloc_node(NODE_EMPTY);
        char c = pat[pos];
        if (c == '(') {
            ++pos;
            bool non_cap = false;
            bool pos_la = false;
            bool neg_la = false;
            if (pos + 1 < len && pat[pos] == '?') {
                char kind = pat[pos + 1];
                if (kind == ':') {
                    non_cap = true;
                    pos += 2;
                } else if (kind == '=') {
                    pos_la = true;
                    pos += 2;
                } else if (kind == '!') {
                    neg_la = true;
                    pos += 2;
                }
            }
            uint32_t grp = 0;
            if (!non_cap && !pos_la && !neg_la) {
                grp = ++num_groups;
                if (grp >= MAX_CAPS) grp = MAX_CAPS - 1;
            }
            uint32_t inner = parse_alt();
            if (pos < len && pat[pos] == ')') ++pos;

            if (pos_la) {
                uint32_t la = alloc_node(NODE_POS_LOOKAHEAD);
                nodes[la].left = inner;
                return la;
            }
            if (neg_la) {
                uint32_t la = alloc_node(NODE_NEG_LOOKAHEAD);
                nodes[la].left = inner;
                return la;
            }
            if (non_cap) {
                return inner;
            }
            uint32_t cb = alloc_node(NODE_CAP_BEGIN);
            nodes[cb].group_id = static_cast<uint8_t>(grp);
            uint32_t ce = alloc_node(NODE_CAP_END);
            nodes[ce].group_id = static_cast<uint8_t>(grp);
            return make_seq(cb, make_seq(inner, ce));
        }
        if (c == '[') {
            return parse_char_class();
        }
        if (c == '.') {
            ++pos;
            return alloc_node(NODE_ANY);
        }
        if (c == '^') {
            ++pos;
            return alloc_node(NODE_ANCHOR_START);
        }
        if (c == '$') {
            ++pos;
            return alloc_node(NODE_ANCHOR_END);
        }
        if (c == '\\' && pos + 1 < len) {
            ++pos;
            char esc = pat[pos++];
            if (esc >= '1' && esc <= '9') {
                uint32_t br = alloc_node(NODE_BACKREF);
                nodes[br].group_id = static_cast<uint8_t>(esc - '0');
                return br;
            }
            if (esc == 'd' || esc == 'D' || esc == 'w' || esc == 'W' || esc == 's' || esc == 'S') {
                uint32_t cid = alloc_class(cc_shorthand(esc));
                uint32_t cl = alloc_node(NODE_CLASS);
                nodes[cl].left = cid;
                return cl;
            }
            uint32_t lit = alloc_node(NODE_LIT);
            if (esc == 'n') lit = (nodes[lit].byte_val = '\n', lit);
            else if (esc == 't') lit = (nodes[lit].byte_val = '\t', lit);
            else nodes[lit].byte_val = static_cast<uint8_t>(esc);
            return lit;
        }
        ++pos;
        uint32_t lit = alloc_node(NODE_LIT);
        nodes[lit].byte_val = static_cast<uint8_t>(c);
        return lit;
    }
};

} // namespace

bool compile_regex(const char *pattern, CompiledRegex *out) {
    Parser p{};
    p.pat = pattern;
    p.pos = 0;
    p.len = static_cast<uint32_t>(strlen(pattern));
    p.nodes = static_cast<Node *>(glorp_malloc(sizeof(Node) * MAX_NODES));
    p.classes = static_cast<CharClass *>(glorp_malloc(sizeof(CharClass) * MAX_CLASSES));
    if (!p.nodes || !p.classes) return false;
    p.num_nodes = 0;
    p.num_classes = 0;
    p.num_groups = 0;
    p.error = false;

    uint32_t body = p.parse_alt();
    uint32_t cb0 = p.alloc_node(NODE_CAP_BEGIN);
    p.nodes[cb0].group_id = 0;
    uint32_t ce0 = p.alloc_node(NODE_CAP_END);
    p.nodes[ce0].group_id = 0;
    uint32_t root = p.make_seq(cb0, p.make_seq(body, ce0));

    out->nodes = p.nodes;
    out->num_nodes = p.num_nodes;
    out->classes = p.classes;
    out->num_classes = p.num_classes;
    out->root = root;
    out->num_groups = p.num_groups + 1;
    return !p.error;
}
