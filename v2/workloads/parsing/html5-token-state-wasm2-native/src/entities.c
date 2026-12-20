#include "entities.h"
#include "glorp_shim.h"

static const HtmlEntityDef g_entities[] = {
    /* Legacy semicolon-optional HTML4 entities (both forms per WHATWG table) */
    {"amp", 0x0026, 0}, {"amp;", 0x0026, 0},
    {"lt", 0x003C, 0}, {"lt;", 0x003C, 0},
    {"gt", 0x003E, 0}, {"gt;", 0x003E, 0},
    {"quot", 0x0022, 0}, {"quot;", 0x0022, 0},
    {"apos;", 0x0027, 0},
    {"nbsp", 0x00A0, 0}, {"nbsp;", 0x00A0, 0},
    {"iexcl", 0x00A1, 0}, {"iexcl;", 0x00A1, 0},
    {"cent", 0x00A2, 0}, {"cent;", 0x00A2, 0},
    {"pound", 0x00A3, 0}, {"pound;", 0x00A3, 0},
    {"curren", 0x00A4, 0}, {"curren;", 0x00A4, 0},
    {"yen", 0x00A5, 0}, {"yen;", 0x00A5, 0},
    {"brvbar", 0x00A6, 0}, {"brvbar;", 0x00A6, 0},
    {"sect", 0x00A7, 0}, {"sect;", 0x00A7, 0},
    {"uml", 0x00A8, 0}, {"uml;", 0x00A8, 0},
    {"copy", 0x00A9, 0}, {"copy;", 0x00A9, 0},
    {"COPY", 0x00A9, 0}, {"COPY;", 0x00A9, 0},
    {"ordf", 0x00AA, 0}, {"ordf;", 0x00AA, 0},
    {"laquo", 0x00AB, 0}, {"laquo;", 0x00AB, 0},
    {"not", 0x00AC, 0}, {"not;", 0x00AC, 0},
    {"shy", 0x00AD, 0}, {"shy;", 0x00AD, 0},
    {"reg", 0x00AE, 0}, {"reg;", 0x00AE, 0},
    {"REG", 0x00AE, 0}, {"REG;", 0x00AE, 0},
    {"macr", 0x00AF, 0}, {"macr;", 0x00AF, 0},
    {"deg", 0x00B0, 0}, {"deg;", 0x00B0, 0},
    {"plusmn", 0x00B1, 0}, {"plusmn;", 0x00B1, 0},
    {"sup2", 0x00B2, 0}, {"sup2;", 0x00B2, 0},
    {"sup3", 0x00B3, 0}, {"sup3;", 0x00B3, 0},
    {"acute", 0x00B4, 0}, {"acute;", 0x00B4, 0},
    {"micro", 0x00B5, 0}, {"micro;", 0x00B5, 0},
    {"para", 0x00B6, 0}, {"para;", 0x00B6, 0},
    {"middot", 0x00B7, 0}, {"middot;", 0x00B7, 0},
    {"cedil", 0x00B8, 0}, {"cedil;", 0x00B8, 0},
    {"sup1", 0x00B9, 0}, {"sup1;", 0x00B9, 0},
    {"ordm", 0x00BA, 0}, {"ordm;", 0x00BA, 0},
    {"raquo", 0x00BB, 0}, {"raquo;", 0x00BB, 0},
    {"frac14", 0x00BC, 0}, {"frac14;", 0x00BC, 0},
    {"frac12", 0x00BD, 0}, {"frac12;", 0x00BD, 0},
    {"frac34", 0x00BE, 0}, {"frac34;", 0x00BE, 0},
    {"iquest", 0x00BF, 0}, {"iquest;", 0x00BF, 0},
    {"Agrave", 0x00C0, 0}, {"Agrave;", 0x00C0, 0},
    {"Aacute", 0x00C1, 0}, {"Aacute;", 0x00C1, 0},
    {"Acirc", 0x00C2, 0}, {"Acirc;", 0x00C2, 0},
    {"Atilde", 0x00C3, 0}, {"Atilde;", 0x00C3, 0},
    {"Auml", 0x00C4, 0}, {"Auml;", 0x00C4, 0},
    {"Aring", 0x00C5, 0}, {"Aring;", 0x00C5, 0},
    {"AElig", 0x00C6, 0}, {"AElig;", 0x00C6, 0},
    {"Ccedil", 0x00C7, 0}, {"Ccedil;", 0x00C7, 0},
    {"Egrave", 0x00C8, 0}, {"Egrave;", 0x00C8, 0},
    {"Eacute", 0x00C9, 0}, {"Eacute;", 0x00C9, 0},
    {"agrave", 0x00E0, 0}, {"agrave;", 0x00E0, 0},
    {"aacute", 0x00E1, 0}, {"aacute;", 0x00E1, 0},
    {"acirc", 0x00E2, 0}, {"acirc;", 0x00E2, 0},
    {"atilde", 0x00E3, 0}, {"atilde;", 0x00E3, 0},
    {"auml", 0x00E4, 0}, {"auml;", 0x00E4, 0},
    {"aring", 0x00E5, 0}, {"aring;", 0x00E5, 0},
    {"aelig", 0x00E6, 0}, {"aelig;", 0x00E6, 0},
    {"ccedil", 0x00E7, 0}, {"ccedil;", 0x00E7, 0},
    {"egrave", 0x00E8, 0}, {"egrave;", 0x00E8, 0},
    {"eacute", 0x00E9, 0}, {"eacute;", 0x00E9, 0},
    {"ecirc", 0x00EA, 0}, {"ecirc;", 0x00EA, 0},
    {"euml", 0x00EB, 0}, {"euml;", 0x00EB, 0},
    {"ntilde", 0x00F1, 0}, {"ntilde;", 0x00F1, 0},
    {"ouml", 0x00F6, 0}, {"ouml;", 0x00F6, 0},
    {"divide", 0x00F7, 0}, {"divide;", 0x00F7, 0},
    {"uuml", 0x00FC, 0}, {"uuml;", 0x00FC, 0},
    {"times", 0x00D7, 0}, {"times;", 0x00D7, 0},
    {"szlig", 0x00DF, 0}, {"szlig;", 0x00DF, 0},
    /* Semicolon-required HTML5 named references & multi-codepoint refs */
    {"AMP;", 0x0026, 0}, {"LT;", 0x003C, 0}, {"GT;", 0x003E, 0}, {"QUOT;", 0x0022, 0},
    {"Tab;", 0x0009, 0}, {"NewLine;", 0x000A, 0},
    {"excl;", 0x0021, 0}, {"num;", 0x0023, 0}, {"dollar;", 0x0024, 0}, {"percnt;", 0x0025, 0},
    {"lpar;", 0x0028, 0}, {"rpar;", 0x0029, 0}, {"ast;", 0x002A, 0}, {"plus;", 0x002B, 0},
    {"comma;", 0x002C, 0}, {"period;", 0x002E, 0}, {"sol;", 0x002F, 0}, {"colon;", 0x003A, 0},
    {"semi;", 0x003B, 0}, {"equals;", 0x003D, 0}, {"quest;", 0x003F, 0}, {"commat;", 0x0040, 0},
    {"lsqb;", 0x005B, 0}, {"bsol;", 0x005C, 0}, {"rsqb;", 0x005D, 0}, {"Hat;", 0x005E, 0},
    {"lowbar;", 0x005F, 0}, {"grave;", 0x0060, 0}, {"lcub;", 0x007B, 0}, {"verbar;", 0x007C, 0},
    {"rcub;", 0x007D, 0}, {"tilde;", 0x02DC, 0},
    {"ensp;", 0x2002, 0}, {"emsp;", 0x2003, 0}, {"thinsp;", 0x2009, 0}, {"zwnj;", 0x200C, 0},
    {"zwj;", 0x200D, 0}, {"lrm;", 0x200E, 0}, {"rlm;", 0x200F, 0},
    {"ndash;", 0x2013, 0}, {"mdash;", 0x2014, 0},
    {"lsquo;", 0x2018, 0}, {"rsquo;", 0x2019, 0}, {"sbquo;", 0x201A, 0},
    {"ldquo;", 0x201C, 0}, {"rdquo;", 0x201D, 0}, {"bdquo;", 0x201E, 0},
    {"dagger;", 0x2020, 0}, {"Dagger;", 0x2021, 0}, {"bull;", 0x2022, 0}, {"hellip;", 0x2026, 0},
    {"permil;", 0x2030, 0}, {"prime;", 0x2032, 0}, {"Prime;", 0x2033, 0},
    {"lsaquo;", 0x2039, 0}, {"rsaquo;", 0x203A, 0}, {"oline;", 0x203E, 0},
    {"euro;", 0x20AC, 0}, {"trade;", 0x2122, 0},
    {"larr;", 0x2190, 0}, {"uarr;", 0x2191, 0}, {"rarr;", 0x2192, 0}, {"darr;", 0x2193, 0},
    {"harr;", 0x2194, 0}, {"crarr;", 0x21B5, 0}, {"lArr;", 0x21D0, 0}, {"rArr;", 0x21D2, 0},
    {"hArr;", 0x21D4, 0},
    {"forall;", 0x2200, 0}, {"part;", 0x2202, 0}, {"exist;", 0x2203, 0}, {"empty;", 0x2205, 0},
    {"nabla;", 0x2207, 0}, {"isin;", 0x2208, 0}, {"notin;", 0x2209, 0}, {"ni;", 0x220B, 0},
    {"prod;", 0x220F, 0}, {"sum;", 0x2211, 0}, {"minus;", 0x2212, 0}, {"lowast;", 0x2217, 0},
    {"radic;", 0x221A, 0}, {"prop;", 0x221D, 0}, {"infin;", 0x221E, 0}, {"ang;", 0x2220, 0},
    {"and;", 0x2227, 0}, {"or;", 0x2228, 0}, {"cap;", 0x2229, 0}, {"cup;", 0x222A, 0},
    {"int;", 0x222B, 0}, {"there4;", 0x2234, 0}, {"sim;", 0x223C, 0}, {"cong;", 0x2245, 0},
    {"asymp;", 0x2248, 0}, {"ne;", 0x2260, 0}, {"equiv;", 0x2261, 0}, {"le;", 0x2264, 0},
    {"ge;", 0x2265, 0}, {"sub;", 0x2282, 0}, {"sup;", 0x2283, 0}, {"nsub;", 0x2284, 0},
    {"sube;", 0x2286, 0}, {"supe;", 0x2287, 0}, {"oplus;", 0x2295, 0}, {"otimes;", 0x2297, 0},
    {"perp;", 0x22A5, 0}, {"sdot;", 0x22C5, 0},
    {"alpha;", 0x03B1, 0}, {"beta;", 0x03B2, 0}, {"gamma;", 0x03B3, 0}, {"delta;", 0x03B4, 0},
    {"epsilon;", 0x03B5, 0}, {"zeta;", 0x03B6, 0}, {"eta;", 0x03B7, 0}, {"theta;", 0x03B8, 0},
    {"lambda;", 0x03BB, 0}, {"mu;", 0x03BC, 0}, {"pi;", 0x03C0, 0}, {"sigma;", 0x03C3, 0},
    {"omega;", 0x03C9, 0}, {"Omega;", 0x03A9, 0},
    {"spades;", 0x2660, 0}, {"clubs;", 0x2663, 0}, {"hearts;", 0x2665, 0}, {"diams;", 0x2666, 0},
    /* Multi-codepoint WHATWG entities */
    {"NotEqualTilde;", 0x2242, 0x0338},
    {"NotGreaterFullEqual;", 0x2267, 0x0338},
    {"NotSucceedsEqual;", 0x2AB0, 0x0338},
    {"ThickSpace;", 0x205F, 0x200A},
    {"bne;", 0x003D, 0x20E5},
    {"nvlt;", 0x003C, 0x20D2},
    {"nvgt;", 0x003E, 0x20D2},
};

static int32_t trie_alloc_node(EntityTrie *trie, uint8_t ch) {
    if (trie->count >= trie->cap) {
        size_t new_cap = trie->cap == 0 ? 1024 : trie->cap * 2;
        EntityTrieNode *nn = (EntityTrieNode *)glorp_realloc(trie->nodes, new_cap * sizeof(EntityTrieNode));
        if (!nn) return -1;
        trie->nodes = nn;
        trie->cap = new_cap;
    }
    int32_t idx = (int32_t)trie->count++;
    trie->nodes[idx].child_head = -1;
    trie->nodes[idx].sibling_next = -1;
    trie->nodes[idx].entity_idx = -1;
    trie->nodes[idx].ch = ch;
    return idx;
}

void html5_entity_trie_init(EntityTrie *trie) {
    trie->nodes = NULL;
    trie->count = 0;
    trie->cap = 0;
    trie_alloc_node(trie, 0); /* root at index 0 */

    size_t num_ent = sizeof(g_entities) / sizeof(g_entities[0]);
    for (size_t i = 0; i < num_ent; i++) {
        const char *name = g_entities[i].name;
        int32_t cur = 0;
        for (size_t k = 0; name[k] != '\0'; k++) {
            uint8_t c = (uint8_t)name[k];
            int32_t ch_node = trie->nodes[cur].child_head;
            int32_t found = -1;
            while (ch_node != -1) {
                if (trie->nodes[ch_node].ch == c) {
                    found = ch_node;
                    break;
                }
                ch_node = trie->nodes[ch_node].sibling_next;
            }
            if (found == -1) {
                found = trie_alloc_node(trie, c);
                if (found < 0) return;
                trie->nodes[found].sibling_next = trie->nodes[cur].child_head;
                trie->nodes[cur].child_head = found;
            }
            cur = found;
        }
        trie->nodes[cur].entity_idx = (int32_t)i;
    }
}

int32_t html5_entity_trie_match(const EntityTrie *trie, const char *input, size_t len, size_t *matched_len) {
    int32_t cur = 0;
    int32_t best_idx = -1;
    size_t best_len = 0;

    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)input[i];
        int32_t ch_node = trie->nodes[cur].child_head;
        int32_t next = -1;
        while (ch_node != -1) {
            if (trie->nodes[ch_node].ch == c) {
                next = ch_node;
                break;
            }
            ch_node = trie->nodes[ch_node].sibling_next;
        }
        if (next == -1) break;
        cur = next;
        if (trie->nodes[cur].entity_idx != -1) {
            best_idx = trie->nodes[cur].entity_idx;
            best_len = i + 1;
        }
    }
    *matched_len = best_len;
    return best_idx;
}

const HtmlEntityDef *html5_entity_get(int32_t idx) {
    size_t num_ent = sizeof(g_entities) / sizeof(g_entities[0]);
    if (idx < 0 || (size_t)idx >= num_ent) return NULL;
    return &g_entities[idx];
}

uint32_t html5_numeric_charref_fixup(uint32_t cp, bool *had_error) {
    static const uint16_t win1252[32] = {
        0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
        0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178
    };
    if (cp == 0) {
        *had_error = true;
        return 0xFFFD;
    }
    if (cp > 0x10FFFF) {
        *had_error = true;
        return 0xFFFD;
    }
    if (cp >= 0xD800 && cp <= 0xDFFF) {
        *had_error = true;
        return 0xFFFD;
    }
    if (cp >= 0x80 && cp <= 0x9F) {
        *had_error = true;
        return win1252[cp - 0x80];
    }
    return cp;
}

size_t html5_encode_utf8(uint32_t cp, char *out) {
    if (cp <= 0x7F) {
        out[0] = (char)cp;
        return 1;
    } else if (cp <= 0x7FF) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    } else if (cp <= 0xFFFF) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    } else {
        out[0] = (char)(0xF0 | (cp >> 18));
        out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[3] = (char)(0x80 | (cp & 0x3F));
        return 4;
    }
}
