module gitignore;

import fnmatch;

@nogc nothrow:

struct IgnoreRule {
    const(char)[] pattern;
    bool negated;
    bool dirOnly;
    bool anchored;
    bool valid;
}

IgnoreRule parseIgnoreLine(const(char)[] raw) {
    IgnoreRule r;
    r.valid = false;
    if (raw.length == 0) return r;

    // Trim trailing unescaped spaces
    size_t end = raw.length;
    while (end > 0 && raw[end - 1] == ' ') {
        if (end >= 2 && raw[end - 2] == '\\') break;
        end--;
    }
    if (end == 0) return r;
    const(char)[] line = raw[0 .. end];

    // Comment line unless escaped
    if (line[0] == '#') return r;

    if (line[0] == '!') {
        r.negated = true;
        line = line[1 .. line.length];
        if (line.length == 0) return r;
    }

    // Trailing slash indicates directory-only match
    if (line.length > 1 && line[line.length - 1] == '/') {
        r.dirOnly = true;
        line = line[0 .. line.length - 1];
    }

    if (line.length > 0 && line[0] == '/') {
        r.anchored = true;
        line = line[1 .. line.length];
    } else {
        for (size_t i = 0; i < line.length; i++) {
            if (line[i] == '/') {
                r.anchored = true;
                break;
            }
        }
    }

    if (line.length == 0) return r;
    r.pattern = line;
    r.valid = true;
    return r;
}

private bool matchSegments(const(char)[] pat, size_t pOff, const(char)[] path, size_t sOff) {
    // Advance segment-by-segment across '/' boundaries, supporting '**'
    if (pOff > pat.length && sOff > path.length) return true;

    while (pOff <= pat.length && sOff <= path.length) {
        size_t pNext = pOff;
        while (pNext < pat.length && pat[pNext] != '/') pNext++;
        const(char)[] pSeg = (pOff <= pat.length) ? pat[pOff .. pNext] : "";

        if (pSeg == "**") {
            size_t afterStarStar = (pNext < pat.length) ? pNext + 1 : pat.length + 1;
            // '**' at end matches everything remaining
            if (pNext == pat.length) return true;
            // Zero segments consumed
            if (matchSegments(pat, afterStarStar, path, sOff)) return true;
            // Consume one or more segments
            size_t cur = sOff;
            while (cur < path.length) {
                size_t sNext = cur;
                while (sNext < path.length && path[sNext] != '/') sNext++;
                size_t nextStart = (sNext < path.length) ? sNext + 1 : path.length + 1;
                if (matchSegments(pat, afterStarStar, path, nextStart)) return true;
                if (sNext == path.length) break;
                cur = sNext + 1;
            }
            return false;
        }

        if (sOff > path.length || pOff > pat.length) break;

        size_t sNext = sOff;
        while (sNext < path.length && path[sNext] != '/') sNext++;
        const(char)[] sSeg = path[sOff .. sNext];

        if (!fnmatchGlob(pSeg, sSeg, FNM_PATHNAME | FNM_EXTMATCH)) {
            return false;
        }

        bool pDone = (pNext == pat.length);
        bool sDone = (sNext == path.length);
        if (pDone && sDone) return true;
        if (pDone || sDone) return false;

        pOff = pNext + 1;
        sOff = sNext + 1;
    }

    return pOff > pat.length && sOff > path.length;
}

private const(char)[] baseNameOf(const(char)[] path) {
    size_t lastSlash = size_t.max;
    for (size_t i = 0; i < path.length; i++) {
        if (path[i] == '/') lastSlash = i;
    }
    return (lastSlash == size_t.max) ? path : path[lastSlash + 1 .. path.length];
}

bool matchIgnoreRule(const ref IgnoreRule rule, const(char)[] path, bool isDir) {
    if (!rule.valid) return false;
    if (rule.dirOnly && !isDir) return false;

    if (!rule.anchored) {
        return fnmatchGlob(rule.pattern, baseNameOf(path), FNM_PATHNAME | FNM_EXTMATCH);
    }
    return matchSegments(rule.pattern, 0, path, 0);
}

struct IgnoreOutcome {
    bool ignored;
    int lastRuleIdx;
}

IgnoreOutcome evaluateGitignore(const(IgnoreRule)[] rules, const(char)[] path, bool isDir) {
    IgnoreOutcome outc;
    outc.ignored = false;
    outc.lastRuleIdx = -1;

    // Check parent directories top-down first: if a parent dir is ignored, children cannot be un-ignored
    for (size_t i = 0; i < path.length; i++) {
        if (path[i] == '/') {
            const(char)[] parent = path[0 .. i];
            bool pIgnored = false;
            int pIdx = -1;
            for (size_t r = 0; r < rules.length; r++) {
                if (matchIgnoreRule(rules[r], parent, true)) {
                    pIgnored = !rules[r].negated;
                    pIdx = cast(int) r;
                }
            }
            if (pIgnored) {
                outc.ignored = true;
                outc.lastRuleIdx = pIdx;
                return outc;
            }
        }
    }

    for (size_t r = 0; r < rules.length; r++) {
        if (matchIgnoreRule(rules[r], path, isDir)) {
            outc.ignored = !rules[r].negated;
            outc.lastRuleIdx = cast(int) r;
        }
    }
    return outc;
}
