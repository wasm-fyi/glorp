module slp_index;

import types;

/// O(height) random-access single character lookup in the Straight-Line Program (SLP)
ubyte slpCharAt(const(SLPGrammar)* g, int sym, ulong pos) {
    int cur = sym;
    ulong offset = pos;
    while (cur >= 256) {
        const(SLPRule)* r = &g.rules[cur];
        int l = r.left;
        ulong leftLen = g.rules[l].len;
        if (offset < leftLen) {
            cur = l;
        } else {
            offset -= leftLen;
            cur = r.right;
        }
    }
    return cast(ubyte)cur;
}

/// Extract substring [pos, pos + len) directly from SLP without full decompression
void slpExtract(const(SLPGrammar)* g, int sym, ulong pos, ulong len, ubyte* outBuf) {
    if (len == 0) return;
    if (sym < 256) {
        outBuf[0] = cast(ubyte)sym;
        return;
    }
    const(SLPRule)* r = &g.rules[sym];
    int l = r.left;
    int rt = r.right;
    ulong leftLen = g.rules[l].len;

    if (pos + len <= leftLen) {
        slpExtract(g, l, pos, len, outBuf);
    } else if (pos >= leftLen) {
        slpExtract(g, rt, pos - leftLen, len, outBuf);
    } else {
        ulong takeLeft = leftLen - pos;
        slpExtract(g, l, pos, takeLeft, outBuf);
        slpExtract(g, rt, 0, len - takeLeft, outBuf + takeLeft);
    }
}

/// O(height) grammar-accelerated prefix rank of '{' delimiters in [0, pos)
ulong slpRankBrace(const(SLPGrammar)* g, int sym, ulong pos) {
    int cur = sym;
    ulong rem = pos;
    ulong acc = 0;
    while (rem > 0) {
        const(SLPRule)* r = &g.rules[cur];
        if (rem >= r.len) {
            acc += r.countA;
            break;
        }
        if (cur < 256) {
            break;
        }
        int l = r.left;
        ulong leftLen = g.rules[l].len;
        if (rem <= leftLen) {
            cur = l;
        } else {
            acc += g.rules[l].countA;
            rem -= leftLen;
            cur = r.right;
        }
    }
    return acc;
}
