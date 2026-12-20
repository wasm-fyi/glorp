module range;
import semver;

enum CmpOp : char {
    EQ,
    LT,
    LE,
    GT,
    GE,
}

struct Comparator {
    CmpOp op;
    SemVer ver;
    bool match_any;
}

const usz MAX_CMPS_PER_SET = 8;
const usz MAX_OR_SETS = 6;

struct ComparatorSet {
    Comparator[MAX_CMPS_PER_SET] cmps;
    usz len;
}

struct RangeAst {
    ComparatorSet[MAX_OR_SETS] sets;
    usz len;
}

struct PartialVer {
    bool has_major;
    bool major_wild;
    uint major;
    bool has_minor;
    bool minor_wild;
    uint minor;
    bool has_patch;
    bool patch_wild;
    uint patch;
    PreToken[semver::MAX_PRERELEASE] pre;
    usz pre_len;
}

fn bool is_space(char c) @inline {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

fn void skip_spaces(char* buf, usz len, usz* pos) {
    while (*pos < len && is_space(buf[*pos])) (*pos)++;
}

fn bool is_wild_char(char c) @inline {
    return c == 'x' || c == 'X' || c == '*';
}

fn bool parse_partial_part(char* buf, usz len, usz* pos, uint* val, bool* is_wild) {
    usz p = *pos;
    if (p >= len) return false;
    if (is_wild_char(buf[p])) {
        *is_wild = true;
        *val = 0;
        *pos = p + 1;
        return true;
    }
    *is_wild = false;
    return semver::parse_uint_strict(buf, len, pos, val);
}

fn bool parse_partial_ver(char* buf, usz len, usz* pos, PartialVer* out) {
    usz p = *pos;
    if (p < len && (buf[p] == 'v' || buf[p] == 'V')) p++;

    out.has_major = false;
    out.major_wild = false;
    out.major = 0;
    out.has_minor = false;
    out.minor_wild = false;
    out.minor = 0;
    out.has_patch = false;
    out.patch_wild = false;
    out.patch = 0;
    out.pre_len = 0;

    if (!parse_partial_part(buf, len, &p, &out.major, &out.major_wild)) return false;
    out.has_major = true;

    if (p < len && buf[p] == '.') {
        p++;
        if (!parse_partial_part(buf, len, &p, &out.minor, &out.minor_wild)) return false;
        out.has_minor = true;
        if (p < len && buf[p] == '.') {
            p++;
            if (!parse_partial_part(buf, len, &p, &out.patch, &out.patch_wild)) return false;
            out.has_patch = true;
        }
    }

    if (!out.major_wild && !out.minor_wild && !out.patch_wild && out.has_patch) {
        if (p < len && buf[p] == '-') {
            p++;
            if (!semver::parse_prerelease_list(buf, len, &p, &out.pre[0], &out.pre_len)) return false;
        }
        if (p < len && buf[p] == '+') {
            p++;
            char* bp;
            usz bl;
            if (!semver::parse_build_list(buf, len, &p, &bp, &bl)) return false;
        }
    }

    *pos = p;
    return true;
}

fn SemVer make_ver(uint maj, uint min, uint pat, PreToken* pre, usz pre_len) {
    SemVer v;
    v.major = maj;
    v.minor = min;
    v.patch = pat;
    v.pre_len = pre_len;
    for (usz i = 0; i < pre_len; i++) v.pre[i] = pre[i];
    v.build_ptr = null;
    v.build_len = 0;
    return v;
}

fn bool push_cmp(ComparatorSet* set, CmpOp op, SemVer v, bool is_any) {
    if (set.len >= MAX_CMPS_PER_SET) return false;
    Comparator c;
    c.op = op;
    c.ver = v;
    c.match_any = is_any;
    set.cmps[set.len++] = c;
    return true;
}

fn bool expand_tilde(ComparatorSet* set, PartialVer* pv) {
    if (pv.major_wild) {
        return push_cmp(set, CmpOp.GE, make_ver(0, 0, 0, null, 0), true);
    }
    if (!pv.has_minor || pv.minor_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, 0, 0, null, 0), false)) return false;
        return push_cmp(set, CmpOp.LT, make_ver(pv.major + 1, 0, 0, null, 0), false);
    }
    if (!pv.has_patch || pv.patch_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, pv.minor, 0, null, 0), false)) return false;
        return push_cmp(set, CmpOp.LT, make_ver(pv.major, pv.minor + 1, 0, null, 0), false);
    }
    if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, pv.minor, pv.patch, &pv.pre[0], pv.pre_len), false)) return false;
    return push_cmp(set, CmpOp.LT, make_ver(pv.major, pv.minor + 1, 0, null, 0), false);
}

fn bool expand_caret(ComparatorSet* set, PartialVer* pv) {
    if (pv.major_wild) {
        return push_cmp(set, CmpOp.GE, make_ver(0, 0, 0, null, 0), true);
    }
    if (!pv.has_minor || pv.minor_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, 0, 0, null, 0), false)) return false;
        return push_cmp(set, CmpOp.LT, make_ver(pv.major + 1, 0, 0, null, 0), false);
    }
    if (!pv.has_patch || pv.patch_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, pv.minor, 0, null, 0), false)) return false;
        if (pv.major == 0) {
            return push_cmp(set, CmpOp.LT, make_ver(0, pv.minor + 1, 0, null, 0), false);
        }
        return push_cmp(set, CmpOp.LT, make_ver(pv.major + 1, 0, 0, null, 0), false);
    }
    if (!push_cmp(set, CmpOp.GE, make_ver(pv.major, pv.minor, pv.patch, &pv.pre[0], pv.pre_len), false)) return false;
    if (pv.major > 0) {
        return push_cmp(set, CmpOp.LT, make_ver(pv.major + 1, 0, 0, null, 0), false);
    }
    if (pv.minor > 0) {
        return push_cmp(set, CmpOp.LT, make_ver(0, pv.minor + 1, 0, null, 0), false);
    }
    return push_cmp(set, CmpOp.LT, make_ver(0, 0, pv.patch + 1, null, 0), false);
}

fn bool expand_plain(ComparatorSet* set, bool has_op, CmpOp op, PartialVer* pv) {
    bool is_x = pv.major_wild || (pv.has_minor && pv.minor_wild) || (pv.has_patch && pv.patch_wild) || !pv.has_minor || !pv.has_patch;
    if (!is_x) {
        return push_cmp(set, has_op ? op : CmpOp.EQ, make_ver(pv.major, pv.minor, pv.patch, &pv.pre[0], pv.pre_len), false);
    }
    if (pv.major_wild) {
        if (has_op && (op == CmpOp.LT || op == CmpOp.GT)) {
            return push_cmp(set, CmpOp.LT, make_ver(0, 0, 0, null, 0), false);
        }
        return push_cmp(set, CmpOp.GE, make_ver(0, 0, 0, null, 0), true);
    }
    uint maj = pv.major;
    uint min = (pv.has_minor && !pv.minor_wild) ? pv.minor : 0;
    if (!has_op || op == CmpOp.EQ) {
        if (!pv.has_minor || pv.minor_wild) {
            if (!push_cmp(set, CmpOp.GE, make_ver(maj, 0, 0, null, 0), false)) return false;
            return push_cmp(set, CmpOp.LT, make_ver(maj + 1, 0, 0, null, 0), false);
        }
        if (!push_cmp(set, CmpOp.GE, make_ver(maj, min, 0, null, 0), false)) return false;
        return push_cmp(set, CmpOp.LT, make_ver(maj, min + 1, 0, null, 0), false);
    }
    if (op == CmpOp.GE || op == CmpOp.LT) {
        return push_cmp(set, op, make_ver(maj, min, 0, null, 0), false);
    }
    // > or <= on x-range
    if (!pv.has_minor || pv.minor_wild) {
        return push_cmp(set, op == CmpOp.GT ? CmpOp.GE : CmpOp.LT, make_ver(maj + 1, 0, 0, null, 0), false);
    }
    return push_cmp(set, op == CmpOp.GT ? CmpOp.GE : CmpOp.LT, make_ver(maj, min + 1, 0, null, 0), false);
}

fn bool expand_hyphen(ComparatorSet* set, PartialVer* lo, PartialVer* hi) {
    if (lo.major_wild) {
        // any lower bound
    } else if (!lo.has_minor || lo.minor_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(lo.major, 0, 0, null, 0), false)) return false;
    } else if (!lo.has_patch || lo.patch_wild) {
        if (!push_cmp(set, CmpOp.GE, make_ver(lo.major, lo.minor, 0, null, 0), false)) return false;
    } else {
        if (!push_cmp(set, CmpOp.GE, make_ver(lo.major, lo.minor, lo.patch, &lo.pre[0], lo.pre_len), false)) return false;
    }

    if (hi.major_wild) {
        return push_cmp(set, CmpOp.GE, make_ver(0, 0, 0, null, 0), true);
    }
    if (!hi.has_minor || hi.minor_wild) {
        return push_cmp(set, CmpOp.LT, make_ver(hi.major + 1, 0, 0, null, 0), false);
    }
    if (!hi.has_patch || hi.patch_wild) {
        return push_cmp(set, CmpOp.LT, make_ver(hi.major, hi.minor + 1, 0, null, 0), false);
    }
    return push_cmp(set, CmpOp.LE, make_ver(hi.major, hi.minor, hi.patch, &hi.pre[0], hi.pre_len), false);
}

fn bool parse_range_set(char* buf, usz len, usz* pos, ComparatorSet* set) {
    set.len = 0;
    usz p = *pos;
    skip_spaces(buf, len, &p);
    if (p >= len || (p + 1 < len && buf[p] == '|' && buf[p + 1] == '|')) {
        // Empty set means "*"
        *pos = p;
        return push_cmp(set, CmpOp.GE, make_ver(0, 0, 0, null, 0), true);
    }

    while (p < len) {
        skip_spaces(buf, len, &p);
        if (p >= len) break;
        if (p + 1 < len && buf[p] == '|' && buf[p + 1] == '|') break;

        char ch = buf[p];
        if (ch == '^') {
            p++;
            skip_spaces(buf, len, &p);
            PartialVer pv;
            if (!parse_partial_ver(buf, len, &p, &pv)) return false;
            if (!expand_caret(set, &pv)) return false;
        } else if (ch == '~') {
            p++;
            if (p < len && buf[p] == '>') p++;
            skip_spaces(buf, len, &p);
            PartialVer pv;
            if (!parse_partial_ver(buf, len, &p, &pv)) return false;
            if (!expand_tilde(set, &pv)) return false;
        } else if (ch == '>' || ch == '<' || ch == '=') {
            CmpOp op = CmpOp.EQ;
            if (ch == '>') {
                p++;
                if (p < len && buf[p] == '=') { p++; op = CmpOp.GE; }
                else { op = CmpOp.GT; }
            } else if (ch == '<') {
                p++;
                if (p < len && buf[p] == '=') { p++; op = CmpOp.LE; }
                else { op = CmpOp.LT; }
            } else {
                p++;
                op = CmpOp.EQ;
            }
            skip_spaces(buf, len, &p);
            PartialVer pv;
            if (!parse_partial_ver(buf, len, &p, &pv)) return false;
            if (!expand_plain(set, true, op, &pv)) return false;
        } else {
            PartialVer pv;
            if (!parse_partial_ver(buf, len, &p, &pv)) return false;
            usz save = p;
            skip_spaces(buf, len, &p);
            if (p + 1 < len && buf[p] == '-' && (p + 2 >= len || is_space(buf[p + 1]))) {
                p++;
                skip_spaces(buf, len, &p);
                PartialVer hi;
                if (!parse_partial_ver(buf, len, &p, &hi)) return false;
                if (!expand_hyphen(set, &pv, &hi)) return false;
            } else {
                p = save;
                if (!expand_plain(set, false, CmpOp.EQ, &pv)) return false;
            }
        }
    }
    *pos = p;
    return set.len > 0;
}

fn bool parse_range(char* buf, usz len, RangeAst* ast) {
    ast.len = 0;
    usz pos = 0;
    while (true) {
        if (ast.len >= MAX_OR_SETS) return false;
        if (!parse_range_set(buf, len, &pos, &ast.sets[ast.len])) return false;
        ast.len++;
        skip_spaces(buf, len, &pos);
        if (pos + 1 < len && buf[pos] == '|' && buf[pos + 1] == '|') {
            pos += 2;
            continue;
        }
        break;
    }
    return pos == len;
}

fn bool cmp_satisfies(Comparator* c, SemVer* v) {
    if (c.match_any) return true;
    int d = semver::compare_semver(v, &c.ver);
    switch (c.op) {
        case EQ: return d == 0;
        case LT: return d < 0;
        case LE: return d <= 0;
        case GT: return d > 0;
        case GE: return d >= 0;
    }
}

fn bool set_satisfies(ComparatorSet* set, SemVer* v) {
    for (usz i = 0; i < set.len; i++) {
        if (!cmp_satisfies(&set.cmps[i], v)) return false;
    }
    // npm prerelease rule: if v has a prerelease tag, at least one comparator in the set
    // must share the exact [major, minor, patch] tuple AND also have a prerelease tag.
    if (v.pre_len > 0) {
        bool allowed = false;
        for (usz i = 0; i < set.len; i++) {
            Comparator* c = &set.cmps[i];
            if (!c.match_any && c.ver.pre_len > 0 &&
                c.ver.major == v.major && c.ver.minor == v.minor && c.ver.patch == v.patch) {
                allowed = true;
                break;
            }
        }
        if (!allowed) return false;
    }
    return true;
}

fn bool range_satisfies(RangeAst* ast, SemVer* v) {
    for (usz i = 0; i < ast.len; i++) {
        if (set_satisfies(&ast.sets[i], v)) return true;
    }
    return false;
}
