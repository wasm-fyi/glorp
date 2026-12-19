module lexer;

import types;

bool isHSpace(char c) @nogc nothrow {
    return c == ' ' || c == '\t' || c == '\r';
}

bool isAlpha(char c) @nogc nothrow {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

bool isDigit(char c) @nogc nothrow {
    return c >= '0' && c <= '9';
}

bool isIdentChar(char c) @nogc nothrow {
    return isAlpha(c) || isDigit(c) || c == '-';
}

void pushTok(TokKind k, uint off, uint len, uint line, ubyte flags = 0, double numVal = 0.0) @nogc nothrow {
    if (gHcl.tokCount >= MAX_TOKENS) return;
    Token* t = &gHcl.tokens[gHcl.tokCount++];
    t.kind = k;
    t.flags = flags;
    t.off = off;
    t.len = len;
    t.line = line;
    t.numVal = numVal;
}

struct LexState {
    const(char)* src;
    uint len;
    uint pos;
    uint line;
}

bool lexMatches(LexState* ls, const(char)* lit, uint n) @nogc nothrow {
    if (ls.pos + n > ls.len) return false;
    for (uint i = 0; i < n; i++) {
        if (ls.src[ls.pos + i] != lit[i]) return false;
    }
    return true;
}

void skipCommentsAndHSpace(LexState* ls) @nogc nothrow {
    while (ls.pos < ls.len) {
        char c = ls.src[ls.pos];
        if (isHSpace(c)) {
            ls.pos++;
            continue;
        }
        if (c == '#') {
            while (ls.pos < ls.len && ls.src[ls.pos] != '\n') ls.pos++;
            continue;
        }
        if (c == '/' && ls.pos + 1 < ls.len) {
            if (ls.src[ls.pos + 1] == '/') {
                ls.pos += 2;
                while (ls.pos < ls.len && ls.src[ls.pos] != '\n') ls.pos++;
                continue;
            }
            if (ls.src[ls.pos + 1] == '*') {
                ls.pos += 2;
                while (ls.pos + 1 < ls.len) {
                    if (ls.src[ls.pos] == '\n') ls.line++;
                    if (ls.src[ls.pos] == '*' && ls.src[ls.pos + 1] == '/') {
                        ls.pos += 2;
                        break;
                    }
                    ls.pos++;
                }
                continue;
            }
        }
        break;
    }
}

TokKind classifyKeyword(Span sp) @nogc nothrow {
    if (spanEqLit(sp, "true", 4)) return TokKind.KwTrue;
    if (spanEqLit(sp, "false", 5)) return TokKind.KwFalse;
    if (spanEqLit(sp, "null", 4)) return TokKind.KwNull;
    if (spanEqLit(sp, "for", 3)) return TokKind.KwFor;
    if (spanEqLit(sp, "in", 2)) return TokKind.KwIn;
    if (spanEqLit(sp, "if", 2)) return TokKind.KwIf;
    if (spanEqLit(sp, "else", 4)) return TokKind.KwElse;
    if (spanEqLit(sp, "endif", 5)) return TokKind.KwEndif;
    if (spanEqLit(sp, "endfor", 6)) return TokKind.KwEndfor;
    return TokKind.Ident;
}

bool lexExpressionTokens(LexState* ls, bool stopOnTemplateClose) @nogc nothrow;

// Lexes template content inside "..." or already-trimmed heredoc buffer [buf..buf+bufLen]
bool lexTemplateSpan(const(char)* buf, uint bufLen, uint startLine, bool isQuoted) @nogc nothrow {
    char* tmp = cast(char*)glorp_malloc(bufLen + 16);
    uint tmpLen = 0;
    uint i = 0;
    uint line = startLine;

    while (i < bufLen) {
        char c = buf[i];
        // Escaped $$ or %%
        if (i + 1 < bufLen && ((c == '$' && buf[i + 1] == '$') || (c == '%' && buf[i + 1] == '%'))) {
            if (i + 2 < bufLen && buf[i + 2] == '{') {
                tmp[tmpLen++] = c;
                i += 2;
                continue;
            }
        }

        // Template interpolation ${...} or directive %{...}
        if (i + 1 < bufLen && (c == '$' || c == '%') && buf[i + 1] == '{') {
            if (tmpLen > 0) {
                Span sp = poolIntern(tmp, tmpLen);
                pushTok(TokKind.TplLit, sp.off, sp.len, line);
                tmpLen = 0;
            }
            bool isDir = (c == '%');
            i += 2;
            ubyte flags = 0;
            if (i < bufLen && buf[i] == '~') {
                flags |= 1;
                i++;
            }
            pushTok(isDir ? TokKind.TplDirOpen : TokKind.TplOpen, 0, 0, line, flags);

            // Sub-lex expression inside ${ ... } / %{ ... }
            LexState sub;
            sub.src = buf;
            sub.len = bufLen;
            sub.pos = i;
            sub.line = line;
            if (!lexExpressionTokens(&sub, true)) return false;
            i = sub.pos;
            line = sub.line;
            continue;
        }

        if (isQuoted && c == '\\' && i + 1 < bufLen) {
            char esc = buf[i + 1];
            i += 2;
            if (esc == 'n') tmp[tmpLen++] = '\n';
            else if (esc == 't') tmp[tmpLen++] = '\t';
            else if (esc == 'r') tmp[tmpLen++] = '\r';
            else tmp[tmpLen++] = esc;
            continue;
        }

        if (c == '\n') line++;
        tmp[tmpLen++] = c;
        i++;
    }

    if (tmpLen > 0) {
        Span sp = poolIntern(tmp, tmpLen);
        pushTok(TokKind.TplLit, sp.off, sp.len, line);
    }
    pushTok(TokKind.TplEnd, 0, 0, line);
    return true;
}

bool lexQuotedString(LexState* ls) @nogc nothrow {
    uint startLine = ls.line;
    ls.pos++; // skip opening '"'
    uint rawStart = ls.pos;
    uint braceDepth = 0;
    bool inTpl = false;

    while (ls.pos < ls.len) {
        char c = ls.src[ls.pos];
        if (!inTpl) {
            if (c == '\\' && ls.pos + 1 < ls.len) {
                ls.pos += 2;
                continue;
            }
            if (c == '"') {
                uint rawLen = ls.pos - rawStart;
                ls.pos++;
                pushTok(TokKind.QuotedLit, 0, 0, startLine);
                return lexTemplateSpan(ls.src + rawStart, rawLen, startLine, true);
            }
            if ((c == '$' || c == '%') && ls.pos + 1 < ls.len && ls.src[ls.pos + 1] == '{') {
                inTpl = true;
                braceDepth = 1;
                ls.pos += 2;
                continue;
            }
            ls.pos++;
        } else {
            if (c == '"') {
                // Inner string literal inside ${ ... }
                ls.pos++;
                while (ls.pos < ls.len) {
                    if (ls.src[ls.pos] == '\\' && ls.pos + 1 < ls.len) {
                        ls.pos += 2;
                        continue;
                    }
                    if (ls.src[ls.pos] == '"') {
                        ls.pos++;
                        break;
                    }
                    ls.pos++;
                }
                continue;
            }
            if (c == '{') braceDepth++;
            else if (c == '}') {
                braceDepth--;
                if (braceDepth == 0) inTpl = false;
            }
            ls.pos++;
        }
    }
    return false;
}

// Trim minimum common leading spaces/tabs across non-empty lines for indented heredoc <<-
uint trimIndentedHeredoc(const(char)* raw, uint rawLen, char* outBuf) @nogc nothrow {
    uint minIndent = 0xFFFFFFFF;
    uint i = 0;
    while (i < rawLen) {
        uint ls = i;
        uint indent = 0;
        while (i < rawLen && (raw[i] == ' ' || raw[i] == '\t')) {
            indent++;
            i++;
        }
        uint lineContentStart = i;
        while (i < rawLen && raw[i] != '\n') i++;
        uint lineEnd = i;
        if (i < rawLen && raw[i] == '\n') i++;
        if (lineEnd > lineContentStart) {
            // Exclude trailing \r
            uint effectiveEnd = lineEnd;
            if (effectiveEnd > lineContentStart && raw[effectiveEnd - 1] == '\r') effectiveEnd--;
            if (effectiveEnd > lineContentStart && indent < minIndent) {
                minIndent = indent;
            }
        }
        cast(void)ls;
    }
    if (minIndent == 0xFFFFFFFF) minIndent = 0;

    uint outLen = 0;
    i = 0;
    while (i < rawLen) {
        uint skip = 0;
        while (i < rawLen && skip < minIndent && (raw[i] == ' ' || raw[i] == '\t')) {
            i++;
            skip++;
        }
        while (i < rawLen && raw[i] != '\n') {
            if (raw[i] != '\r') {
                outBuf[outLen++] = raw[i];
            }
            i++;
        }
        if (i < rawLen && raw[i] == '\n') {
            outBuf[outLen++] = '\n';
            i++;
        }
    }
    return outLen;
}

bool lexHeredoc(LexState* ls) @nogc nothrow {
    uint startLine = ls.line;
    ls.pos += 2; // skip <<
    bool indented = false;
    if (ls.pos < ls.len && ls.src[ls.pos] == '-') {
        indented = true;
        ls.pos++;
    }
    uint mStart = ls.pos;
    while (ls.pos < ls.len && isIdentChar(ls.src[ls.pos])) ls.pos++;
    uint mLen = ls.pos - mStart;
    if (mLen == 0) return false;

    // Advance to end of opening line
    while (ls.pos < ls.len && ls.src[ls.pos] != '\n') ls.pos++;
    if (ls.pos < ls.len && ls.src[ls.pos] == '\n') {
        ls.pos++;
        ls.line++;
    }

    uint bodyStart = ls.pos;
    uint bodyEnd = bodyStart;
    bool found = false;
    while (ls.pos < ls.len) {
        uint lineStart = ls.pos;
        uint trimPos = lineStart;
        if (indented) {
            while (trimPos < ls.len && (ls.src[trimPos] == ' ' || ls.src[trimPos] == '\t')) trimPos++;
        }
        uint lineEnd = trimPos;
        while (lineEnd < ls.len && ls.src[lineEnd] != '\n' && ls.src[lineEnd] != '\r') lineEnd++;
        if (lineEnd - trimPos == mLen) {
            bool match = true;
            for (uint k = 0; k < mLen; k++) {
                if (ls.src[trimPos + k] != ls.src[mStart + k]) {
                    match = false;
                    break;
                }
            }
            if (match) {
                bodyEnd = lineStart;
                ls.pos = lineEnd;
                if (ls.pos < ls.len && ls.src[ls.pos] == '\r') ls.pos++;
                found = true;
                break;
            }
        }
        ls.pos = lineEnd;
        if (ls.pos < ls.len && ls.src[ls.pos] == '\r') ls.pos++;
        if (ls.pos < ls.len && ls.src[ls.pos] == '\n') {
            ls.pos++;
            ls.line++;
        }
    }
    if (!found) return false;

    uint rawLen = bodyEnd - bodyStart;
    pushTok(TokKind.HeredocStart, 0, 0, startLine, indented ? 1 : 0);
    if (indented) {
        char* trimmed = cast(char*)glorp_malloc(rawLen + 4);
        uint tLen = trimIndentedHeredoc(ls.src + bodyStart, rawLen, trimmed);
        return lexTemplateSpan(trimmed, tLen, startLine + 1, false);
    } else {
        return lexTemplateSpan(ls.src + bodyStart, rawLen, startLine + 1, false);
    }
}

double parseDouble(const(char)* s, uint len) @nogc nothrow {
    double intPart = 0.0;
    uint i = 0;
    while (i < len && isDigit(s[i])) {
        intPart = intPart * 10.0 + cast(double)(s[i] - '0');
        i++;
    }
    if (i < len && s[i] == '.') {
        i++;
        double frac = 0.0;
        double div = 10.0;
        while (i < len && isDigit(s[i])) {
            frac += cast(double)(s[i] - '0') / div;
            div *= 10.0;
            i++;
        }
        intPart += frac;
    }
    return intPart;
}

bool lexExpressionTokens(LexState* ls, bool stopOnTemplateClose) @nogc nothrow {
    int braceBalance = 0;
    while (ls.pos < ls.len) {
        skipCommentsAndHSpace(ls);
        if (ls.pos >= ls.len) break;

        char c = ls.src[ls.pos];
        if (stopOnTemplateClose && braceBalance == 0) {
            if (c == '~' && ls.pos + 1 < ls.len && ls.src[ls.pos + 1] == '}') {
                pushTok(TokKind.TplClose, 0, 0, ls.line, 2);
                ls.pos += 2;
                return true;
            }
            if (c == '}') {
                pushTok(TokKind.TplClose, 0, 0, ls.line, 0);
                ls.pos++;
                return true;
            }
        }

        if (c == '\n') {
            pushTok(TokKind.Newline, 0, 0, ls.line);
            ls.pos++;
            ls.line++;
            continue;
        }

        if (c == '"') {
            if (!lexQuotedString(ls)) return false;
            continue;
        }

        if (c == '<' && ls.pos + 1 < ls.len && ls.src[ls.pos + 1] == '<') {
            if (!lexHeredoc(ls)) return false;
            continue;
        }

        if (isAlpha(c)) {
            uint s = ls.pos;
            while (ls.pos < ls.len && isIdentChar(ls.src[ls.pos])) ls.pos++;
            Span sp = poolIntern(ls.src + s, ls.pos - s);
            TokKind kw = classifyKeyword(sp);
            pushTok(kw, sp.off, sp.len, ls.line);
            continue;
        }

        if (isDigit(c)) {
            uint s = ls.pos;
            while (ls.pos < ls.len && isDigit(ls.src[ls.pos])) ls.pos++;
            if (ls.pos + 1 < ls.len && ls.src[ls.pos] == '.' && isDigit(ls.src[ls.pos + 1])) {
                ls.pos++;
                while (ls.pos < ls.len && isDigit(ls.src[ls.pos])) ls.pos++;
            }
            uint len = ls.pos - s;
            Span sp = poolIntern(ls.src + s, len);
            double nv = parseDouble(ls.src + s, len);
            pushTok(TokKind.Number, sp.off, sp.len, ls.line, 0, nv);
            continue;
        }

        // Multi-char operators
        if (lexMatches(ls, "...", 3)) { pushTok(TokKind.Ellipsis, 0, 0, ls.line); ls.pos += 3; continue; }
        if (lexMatches(ls, ".*", 2)) { pushTok(TokKind.DotStar, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "=>", 2)) { pushTok(TokKind.FatArrow, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "==", 2)) { pushTok(TokKind.Eq, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "!=", 2)) { pushTok(TokKind.Neq, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "<=", 2)) { pushTok(TokKind.Le, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, ">=", 2)) { pushTok(TokKind.Ge, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "&&", 2)) { pushTok(TokKind.AndAnd, 0, 0, ls.line); ls.pos += 2; continue; }
        if (lexMatches(ls, "||", 2)) { pushTok(TokKind.OrOr, 0, 0, ls.line); ls.pos += 2; continue; }

        ls.pos++;
        switch (c) {
            case '{': braceBalance++; pushTok(TokKind.LBrace, 0, 0, ls.line); break;
            case '}': braceBalance--; pushTok(TokKind.RBrace, 0, 0, ls.line); break;
            case '[': pushTok(TokKind.LBracket, 0, 0, ls.line); break;
            case ']': pushTok(TokKind.RBracket, 0, 0, ls.line); break;
            case '(': pushTok(TokKind.LParen, 0, 0, ls.line); break;
            case ')': pushTok(TokKind.RParen, 0, 0, ls.line); break;
            case ',': pushTok(TokKind.Comma, 0, 0, ls.line); break;
            case '.': pushTok(TokKind.Dot, 0, 0, ls.line); break;
            case ':': pushTok(TokKind.Colon, 0, 0, ls.line); break;
            case '?': pushTok(TokKind.Question, 0, 0, ls.line); break;
            case '=': pushTok(TokKind.Assign, 0, 0, ls.line); break;
            case '<': pushTok(TokKind.Lt, 0, 0, ls.line); break;
            case '>': pushTok(TokKind.Gt, 0, 0, ls.line); break;
            case '+': pushTok(TokKind.Plus, 0, 0, ls.line); break;
            case '-': pushTok(TokKind.Minus, 0, 0, ls.line); break;
            case '*': pushTok(TokKind.Star, 0, 0, ls.line); break;
            case '/': pushTok(TokKind.Slash, 0, 0, ls.line); break;
            case '%': pushTok(TokKind.Percent, 0, 0, ls.line); break;
            case '!': pushTok(TokKind.Bang, 0, 0, ls.line); break;
            default: break;
        }
    }
    return !stopOnTemplateClose;
}

bool lexAll() @nogc nothrow {
    LexState ls;
    ls.src = gHcl.src;
    ls.len = gHcl.srcLen;
    ls.pos = 0;
    ls.line = 1;
    bool ok = lexExpressionTokens(&ls, false);
    pushTok(TokKind.Eof, 0, 0, ls.line);
    return ok;
}
