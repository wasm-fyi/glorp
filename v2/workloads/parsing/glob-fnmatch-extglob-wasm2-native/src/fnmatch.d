module fnmatch;

@nogc nothrow:

enum uint FNM_NOESCAPE = 1 << 0;
enum uint FNM_PATHNAME = 1 << 1;
enum uint FNM_PERIOD   = 1 << 2;
enum uint FNM_CASEFOLD = 1 << 3;
enum uint FNM_EXTMATCH = 1 << 4;

private char toLowerAscii(char c) {
    return (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
}

private bool eqChar(char a, char b, uint flags) {
    if ((flags & FNM_CASEFOLD) != 0) {
        return toLowerAscii(a) == toLowerAscii(b);
    }
    return a == b;
}

private bool isAlpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

private bool isDigit(char c) {
    return c >= '0' && c <= '9';
}

private bool isXdigit(char c) {
    return isDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

private bool isSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

private bool isPunct(char c) {
    return (c >= 33 && c <= 47) || (c >= 58 && c <= 64) ||
           (c >= 91 && c <= 96) || (c >= 123 && c <= 126);
}

private bool matchPosixClass(const(char)[] cls, char ch) {
    if (cls == "alpha") return isAlpha(ch);
    if (cls == "digit") return isDigit(ch);
    if (cls == "alnum") return isAlpha(ch) || isDigit(ch);
    if (cls == "xdigit") return isXdigit(ch);
    if (cls == "upper") return ch >= 'A' && ch <= 'Z';
    if (cls == "lower") return ch >= 'a' && ch <= 'z';
    if (cls == "space") return isSpace(ch);
    if (cls == "blank") return ch == ' ' || ch == '\t';
    if (cls == "punct") return isPunct(ch);
    if (cls == "print") return ch >= 32 && ch <= 126;
    if (cls == "graph") return ch >= 33 && ch <= 126;
    if (cls == "cntrl") return ch < 32 || ch == 127;
    return false;
}

private bool matchBracket(const(char)[] pat, size_t* pIdx, char ch, uint flags) {
    size_t i = *pIdx;
    size_t n = pat.length;
    if (i >= n || pat[i] != '[') return false;
    i++;
    if (i >= n) return false;

    bool negate = false;
    if (pat[i] == '!' || pat[i] == '^') {
        negate = true;
        i++;
    }

    bool matched = false;
    bool first = true;
    while (i < n) {
        if (pat[i] == ']' && !first) {
            *pIdx = i + 1;
            return negate ? !matched : matched;
        }
        first = false;

        // POSIX class [:name:]
        if (i + 3 < n && pat[i] == '[' && pat[i + 1] == ':') {
            size_t endCls = i + 2;
            while (endCls + 1 < n && !(pat[endCls] == ':' && pat[endCls + 1] == ']')) {
                endCls++;
            }
            if (endCls + 1 < n) {
                const(char)[] clsName = pat[i + 2 .. endCls];
                char eff = (flags & FNM_CASEFOLD) != 0 ? toLowerAscii(ch) : ch;
                if (matchPosixClass(clsName, eff)) matched = true;
                i = endCls + 2;
                continue;
            }
        }

        char c1 = pat[i];
        if ((flags & FNM_NOESCAPE) == 0 && c1 == '\\' && i + 1 < n) {
            i++;
            c1 = pat[i];
        }
        i++;

        if (i + 1 < n && pat[i] == '-' && pat[i + 1] != ']') {
            i++; // skip '-'
            char c2 = pat[i];
            if ((flags & FNM_NOESCAPE) == 0 && c2 == '\\' && i + 1 < n) {
                i++;
                c2 = pat[i];
            }
            i++;
            char tc = (flags & FNM_CASEFOLD) != 0 ? toLowerAscii(ch) : ch;
            char lo = (flags & FNM_CASEFOLD) != 0 ? toLowerAscii(c1) : c1;
            char hi = (flags & FNM_CASEFOLD) != 0 ? toLowerAscii(c2) : c2;
            if (lo <= tc && tc <= hi) matched = true;
        } else {
            if (eqChar(c1, ch, flags)) matched = true;
        }
    }
    return false;
}

private bool isExtglobPrefix(const(char)[] pat, size_t i) {
    if (i + 1 >= pat.length) return false;
    char c = pat[i];
    return (c == '?' || c == '*' || c == '+' || c == '@' || c == '!') && pat[i + 1] == '(';
}

private size_t findMatchingParen(const(char)[] pat, size_t openIdx) {
    int depth = 1;
    size_t i = openIdx + 1;
    while (i < pat.length) {
        if (pat[i] == '\\' && i + 1 < pat.length) {
            i += 2;
            continue;
        }
        if (pat[i] == '(') depth++;
        else if (pat[i] == ')') {
            depth--;
            if (depth == 0) return i;
        }
        i++;
    }
    return pat.length;
}

private bool matchExtglob(const(char)[] pat, size_t pIdx, const(char)[] str, size_t sIdx, uint flags, int depth) {
    if (depth > 32) return false;
    char kind = pat[pIdx];
    size_t openP = pIdx + 1;
    size_t closeP = findMatchingParen(pat, openP);
    if (closeP >= pat.length) return false;

    const(char)[] inner = pat[openP + 1 .. closeP];
    const(char)[] restPat = pat[closeP + 1 .. pat.length];

    // Check if any branch inside inner matches str[sIdx .. end]
    bool anyBranchMatchesRange(size_t sEnd) {
        size_t bStart = 0;
        int parenDepth = 0;
        for (size_t k = 0; k <= inner.length; k++) {
            if (k < inner.length && inner[k] == '\\' && k + 1 < inner.length) {
                k++;
                continue;
            }
            if (k < inner.length && inner[k] == '(') parenDepth++;
            else if (k < inner.length && inner[k] == ')' && parenDepth > 0) parenDepth--;
            else if (k == inner.length || (inner[k] == '|' && parenDepth == 0)) {
                const(char)[] branch = inner[bStart .. k];
                if (fnmatchRec(branch, 0, str[0 .. sEnd], sIdx, flags & ~FNM_PERIOD, depth + 1)) {
                    return true;
                }
                bStart = k + 1;
            }
        }
        return false;
    }

    if (kind == '?') {
        if (fnmatchRec(restPat, 0, str, sIdx, flags, depth + 1)) return true;
        for (size_t e = sIdx + 1; e <= str.length; e++) {
            if ((flags & FNM_PATHNAME) != 0 && str[e - 1] == '/') break;
            if (anyBranchMatchesRange(e) && fnmatchRec(restPat, 0, str, e, flags, depth + 1)) return true;
        }
        return false;
    }

    if (kind == '@') {
        for (size_t e = sIdx; e <= str.length; e++) {
            if (e > sIdx && (flags & FNM_PATHNAME) != 0 && str[e - 1] == '/') break;
            if (anyBranchMatchesRange(e) && fnmatchRec(restPat, 0, str, e, flags, depth + 1)) return true;
        }
        return false;
    }

    if (kind == '!') {
        for (size_t e = sIdx; e <= str.length; e++) {
            if (e > sIdx && (flags & FNM_PATHNAME) != 0 && str[e - 1] == '/') break;
            if (!anyBranchMatchesRange(e) && fnmatchRec(restPat, 0, str, e, flags, depth + 1)) return true;
        }
        return false;
    }

    if (kind == '*' || kind == '+') {
        if (kind == '*' && fnmatchRec(restPat, 0, str, sIdx, flags, depth + 1)) return true;
        // One or more repetitions
        for (size_t e = sIdx + 1; e <= str.length; e++) {
            if ((flags & FNM_PATHNAME) != 0 && str[e - 1] == '/') break;
            if (anyBranchMatchesRange(e)) {
                if (fnmatchRec(restPat, 0, str, e, flags, depth + 1)) return true;
                if (matchExtglob(pat, pIdx, str, e, flags, depth + 1)) return true;
            }
        }
        return false;
    }

    return false;
}

private bool isLeadingDotBlocked(const(char)[] str, size_t sIdx, uint flags) {
    if ((flags & FNM_PERIOD) == 0) return false;
    if (sIdx >= str.length || str[sIdx] != '.') return false;
    if (sIdx == 0) return true;
    return (flags & FNM_PATHNAME) != 0 && str[sIdx - 1] == '/';
}

private bool fnmatchRec(const(char)[] pat, size_t pIdx, const(char)[] str, size_t sIdx, uint flags, int depth) {
    if (depth > 48) return false;

    // Dual-index backtracking state for simple '*' globs
    size_t starPat = size_t.max;
    size_t starStr = 0;

    while (sIdx < str.length) {
        if (pIdx < pat.length) {
            if ((flags & FNM_EXTMATCH) != 0 && isExtglobPrefix(pat, pIdx)) {
                if (matchExtglob(pat, pIdx, str, sIdx, flags, depth + 1)) return true;
                // Fall through to star backtrack if possible
            } else if (pat[pIdx] == '*') {
                while (pIdx < pat.length && pat[pIdx] == '*') pIdx++;
                if (isLeadingDotBlocked(str, sIdx, flags)) return false;
                starPat = pIdx;
                starStr = sIdx;
                continue;
            } else if (pat[pIdx] == '?') {
                if ((flags & FNM_PATHNAME) != 0 && str[sIdx] == '/') {
                    // cannot match '/'
                } else if (isLeadingDotBlocked(str, sIdx, flags)) {
                    // cannot match leading dot
                } else {
                    pIdx++;
                    sIdx++;
                    continue;
                }
            } else if (pat[pIdx] == '[') {
                if (!((flags & FNM_PATHNAME) != 0 && str[sIdx] == '/') &&
                    !isLeadingDotBlocked(str, sIdx, flags)) {
                    size_t nextP = pIdx;
                    if (matchBracket(pat, &nextP, str[sIdx], flags)) {
                        pIdx = nextP;
                        sIdx++;
                        continue;
                    }
                }
            } else {
                char pc = pat[pIdx];
                size_t step = 1;
                if ((flags & FNM_NOESCAPE) == 0 && pc == '\\' && pIdx + 1 < pat.length) {
                    pc = pat[pIdx + 1];
                    step = 2;
                }
                if (eqChar(pc, str[sIdx], flags)) {
                    pIdx += step;
                    sIdx++;
                    continue;
                }
            }
        }

        if (starPat != size_t.max) {
            if ((flags & FNM_PATHNAME) != 0 && str[starStr] == '/') {
                return false;
            }
            starStr++;
            sIdx = starStr;
            pIdx = starPat;
            continue;
        }
        return false;
    }

    while (pIdx < pat.length && pat[pIdx] == '*') pIdx++;
    if (pIdx < pat.length && (flags & FNM_EXTMATCH) != 0 && isExtglobPrefix(pat, pIdx)) {
        return matchExtglob(pat, pIdx, str, sIdx, flags, depth + 1);
    }
    return pIdx == pat.length;
}

bool fnmatchGlob(const(char)[] pat, const(char)[] str, uint flags) {
    return fnmatchRec(pat, 0, str, 0, flags, 0);
}
