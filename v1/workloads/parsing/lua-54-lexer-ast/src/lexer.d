module lexer;

@nogc nothrow:

enum TokKind : ushort {
    EOF = 0,
    IDENT,
    NUMBER,
    STRING,
    LONG_STRING,
    // Keywords
    KW_AND,
    KW_BREAK,
    KW_DO,
    KW_ELSE,
    KW_ELSEIF,
    KW_END,
    KW_FALSE,
    KW_FOR,
    KW_FUNCTION,
    KW_GOTO,
    KW_IF,
    KW_IN,
    KW_LOCAL,
    KW_NIL,
    KW_NOT,
    KW_OR,
    KW_REPEAT,
    KW_RETURN,
    KW_THEN,
    KW_TRUE,
    KW_UNTIL,
    KW_WHILE,
    // Operators & punctuation
    PLUS,
    MINUS,
    STAR,
    SLASH,
    IDIV,     // //
    PERCENT,
    CARET,
    HASH,
    AMP,
    TILDE,
    PIPE,
    SHL,      // <<
    SHR,      // >>
    DOTDOT,   // ..
    DOTDOTDOT,// ...
    EQ,       // ==
    NE,       // ~=
    LE,       // <=
    GE,       // >=
    LT,
    GT,
    ASSIGN,   // =
    LPAREN,
    RPAREN,
    LBRACE,
    RBRACE,
    LBRACKET,
    RBRACKET,
    DBLCOLON, // ::
    SEMI,
    COLON,
    COMMA,
    DOT,
    ERR
}

struct Token {
    TokKind kind;
    ushort bracketLevel;
    uint identHash;
    ulong numBits;
    ushort line;
    ushort auxLen;
}

enum MAX_TOKENS = 2048;

struct LexerState {
    Token[MAX_TOKENS] tokens;
    int count;
    int longComments;
    int longStrings;
    int shortStrings;
    int lexErrors;
}

private bool isAlpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

private bool isDigit(char c) {
    return c >= '0' && c <= '9';
}

private bool isHexDigit(char c) {
    return isDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

private uint fnv32(const(char)* p, int len) {
    uint h = 2166136261u;
    for (int i = 0; i < len; i++) {
        h ^= cast(uint)cast(ubyte)p[i];
        h *= 16777619u;
    }
    return h;
}

private bool eqStr(const(char)* p, int len, const(char)* kw) {
    int i = 0;
    while (i < len && kw[i] != '\0') {
        if (p[i] != kw[i]) return false;
        i++;
    }
    return i == len && kw[i] == '\0';
}

private TokKind classifyIdent(const(char)* p, int len) {
    if (eqStr(p, len, "and")) return TokKind.KW_AND;
    if (eqStr(p, len, "break")) return TokKind.KW_BREAK;
    if (eqStr(p, len, "do")) return TokKind.KW_DO;
    if (eqStr(p, len, "else")) return TokKind.KW_ELSE;
    if (eqStr(p, len, "elseif")) return TokKind.KW_ELSEIF;
    if (eqStr(p, len, "end")) return TokKind.KW_END;
    if (eqStr(p, len, "false")) return TokKind.KW_FALSE;
    if (eqStr(p, len, "for")) return TokKind.KW_FOR;
    if (eqStr(p, len, "function")) return TokKind.KW_FUNCTION;
    if (eqStr(p, len, "goto")) return TokKind.KW_GOTO;
    if (eqStr(p, len, "if")) return TokKind.KW_IF;
    if (eqStr(p, len, "in")) return TokKind.KW_IN;
    if (eqStr(p, len, "local")) return TokKind.KW_LOCAL;
    if (eqStr(p, len, "nil")) return TokKind.KW_NIL;
    if (eqStr(p, len, "not")) return TokKind.KW_NOT;
    if (eqStr(p, len, "or")) return TokKind.KW_OR;
    if (eqStr(p, len, "repeat")) return TokKind.KW_REPEAT;
    if (eqStr(p, len, "return")) return TokKind.KW_RETURN;
    if (eqStr(p, len, "then")) return TokKind.KW_THEN;
    if (eqStr(p, len, "true")) return TokKind.KW_TRUE;
    if (eqStr(p, len, "until")) return TokKind.KW_UNTIL;
    if (eqStr(p, len, "while")) return TokKind.KW_WHILE;
    return TokKind.IDENT;
}

// Checks for `[===...=== [` starting at src[pos]. Returns '=' count >= 0, or -1 if not a long bracket.
private int checkLongBracketOpen(const(char)* src, int len, int pos) {
    if (pos >= len || src[pos] != '[') return -1;
    int k = pos + 1;
    int eqs = 0;
    while (k < len && src[k] == '=') {
        eqs++;
        k++;
    }
    if (k < len && src[k] == '[') {
        return eqs;
    }
    return -1;
}

// Scans content inside `[===[ ... ]===]` starting right after the opening `[` at contentStart.
// Updates pos to point right after closing `]`, increments line for newlines, and returns content hash.
private bool scanLongBracketBody(const(char)* src, int len, ref int pos, int eqs, ref ushort line, out uint outHash, out ushort outContentLen) {
    int p = pos;
    // Lua 5.4 manual 3.1: first newline immediately following opening bracket is ignored
    if (p < len && src[p] == '\r') {
        p++;
        if (p < len && src[p] == '\n') p++;
        line++;
    } else if (p < len && src[p] == '\n') {
        p++;
        line++;
    }

    uint h = 2166136261u;
    ushort clen = 0;
    while (p < len) {
        if (src[p] == ']') {
            int k = p + 1;
            int matched = 0;
            while (k < len && src[k] == '=' && matched < eqs) {
                matched++;
                k++;
            }
            if (matched == eqs && k < len && src[k] == ']') {
                pos = k + 1;
                outHash = h;
                outContentLen = clen;
                return true;
            }
        }
        if (src[p] == '\n') line++;
        h ^= cast(uint)cast(ubyte)src[p];
        h *= 16777619u;
        clen++;
        p++;
    }
    pos = p;
    outHash = h;
    outContentLen = clen;
    return false;
}

void lexLua54(LexerState* ls, const(char)* src, int len) {
    ls.count = 0;
    ls.longComments = 0;
    ls.longStrings = 0;
    ls.shortStrings = 0;
    ls.lexErrors = 0;

    int i = 0;
    ushort line = 1;

    while (i < len && ls.count < MAX_TOKENS - 1) {
        char c = src[i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\v' || c == '\f') {
            i++;
            continue;
        }
        if (c == '\n') {
            line++;
            i++;
            continue;
        }

        // Comments: -- or --[===[ ... ]===]
        if (c == '-' && i + 1 < len && src[i + 1] == '-') {
            i += 2;
            int eqs = checkLongBracketOpen(src, len, i);
            if (eqs >= 0) {
                i += eqs + 2;
                uint dummyH;
                ushort dummyL;
                if (!scanLongBracketBody(src, len, i, eqs, line, dummyH, dummyL)) {
                    ls.lexErrors++;
                } else {
                    ls.longComments++;
                }
            } else {
                while (i < len && src[i] != '\n') i++;
            }
            continue;
        }

        // Long string: [===[ ... ]===]
        if (c == '[') {
            int eqs = checkLongBracketOpen(src, len, i);
            if (eqs >= 0) {
                i += eqs + 2;
                uint strH;
                ushort strLen;
                if (!scanLongBracketBody(src, len, i, eqs, line, strH, strLen)) {
                    ls.lexErrors++;
                    ls.tokens[ls.count++] = Token(TokKind.ERR, cast(ushort)eqs, 0, 0, line, 0);
                } else {
                    ls.longStrings++;
                    ls.tokens[ls.count++] = Token(TokKind.LONG_STRING, cast(ushort)eqs, strH, 0, line, strLen);
                }
                continue;
            }
        }

        // Short string literal: '...' or "..."
        if (c == '\'' || c == '"') {
            char quote = c;
            i++;
            uint h = 2166136261u;
            ushort slen = 0;
            bool closed = false;
            while (i < len) {
                char sc = src[i];
                if (sc == quote) {
                    i++;
                    closed = true;
                    break;
                }
                if (sc == '\n' || sc == '\r') {
                    break;
                }
                if (sc == '\\' && i + 1 < len) {
                    i++;
                    char esc = src[i];
                    if (esc == 'z') {
                        // Lua 5.4 \z skips following span of whitespace including newlines
                        i++;
                        while (i < len && (src[i] == ' ' || src[i] == '\t' || src[i] == '\r' || src[i] == '\n')) {
                            if (src[i] == '\n') line++;
                            i++;
                        }
                        continue;
                    }
                    h ^= cast(uint)cast(ubyte)esc;
                    h *= 16777619u;
                    slen++;
                    i++;
                    continue;
                }
                h ^= cast(uint)cast(ubyte)sc;
                h *= 16777619u;
                slen++;
                i++;
            }
            if (!closed) {
                ls.lexErrors++;
                ls.tokens[ls.count++] = Token(TokKind.ERR, 0, 0, 0, line, 0);
            } else {
                ls.shortStrings++;
                ls.tokens[ls.count++] = Token(TokKind.STRING, 0, h, 0, line, slen);
            }
            continue;
        }

        // Identifiers / keywords
        if (isAlpha(c)) {
            int start = i;
            i++;
            while (i < len && (isAlpha(src[i]) || isDigit(src[i]))) i++;
            int ilen = i - start;
            TokKind k = classifyIdent(src + start, ilen);
            uint ih = fnv32(src + start, ilen);
            ls.tokens[ls.count++] = Token(k, 0, ih, 0, line, cast(ushort)ilen);
            continue;
        }

        // Numeric literals (dec/hex int & float)
        if (isDigit(c) || (c == '.' && i + 1 < len && isDigit(src[i + 1]))) {
            ulong val = 0;
            bool isHex = false;
            if (c == '0' && i + 1 < len && (src[i + 1] == 'x' || src[i + 1] == 'X')) {
                isHex = true;
                i += 2;
                while (i < len && isHexDigit(src[i])) {
                    char hc = src[i];
                    uint d = isDigit(hc) ? (hc - '0') : ((hc >= 'a' && hc <= 'f') ? (hc - 'a' + 10) : (hc - 'A' + 10));
                    val = (val << 4) | d;
                    i++;
                }
                if (i < len && src[i] == '.') {
                    i++;
                    while (i < len && isHexDigit(src[i])) {
                        val = (val * 131u) ^ cast(ulong)src[i];
                        i++;
                    }
                }
                if (i < len && (src[i] == 'p' || src[i] == 'P')) {
                    i++;
                    if (i < len && (src[i] == '+' || src[i] == '-')) i++;
                    while (i < len && isDigit(src[i])) {
                        val = (val * 17u) ^ cast(ulong)src[i];
                        i++;
                    }
                }
            } else {
                while (i < len && isDigit(src[i])) {
                    val = val * 10u + cast(ulong)(src[i] - '0');
                    i++;
                }
                if (i < len && src[i] == '.') {
                    i++;
                    while (i < len && isDigit(src[i])) {
                        val = (val * 31u) ^ cast(ulong)src[i];
                        i++;
                    }
                }
                if (i < len && (src[i] == 'e' || src[i] == 'E')) {
                    i++;
                    if (i < len && (src[i] == '+' || src[i] == '-')) i++;
                    while (i < len && isDigit(src[i])) {
                        val = (val * 13u) ^ cast(ulong)src[i];
                        i++;
                    }
                }
            }
            ls.tokens[ls.count++] = Token(TokKind.NUMBER, 0, isHex ? 1u : 0u, val, line, 0);
            continue;
        }

        // Operators & delimiters
        TokKind tk = TokKind.ERR;
        int adv = 1;
        switch (c) {
            case '+': tk = TokKind.PLUS; break;
            case '-': tk = TokKind.MINUS; break;
            case '*': tk = TokKind.STAR; break;
            case '%': tk = TokKind.PERCENT; break;
            case '^': tk = TokKind.CARET; break;
            case '#': tk = TokKind.HASH; break;
            case '&': tk = TokKind.AMP; break;
            case '|': tk = TokKind.PIPE; break;
            case '(': tk = TokKind.LPAREN; break;
            case ')': tk = TokKind.RPAREN; break;
            case '{': tk = TokKind.LBRACE; break;
            case '}': tk = TokKind.RBRACE; break;
            case '[': tk = TokKind.LBRACKET; break;
            case ']': tk = TokKind.RBRACKET; break;
            case ';': tk = TokKind.SEMI; break;
            case ',': tk = TokKind.COMMA; break;
            case '/':
                if (i + 1 < len && src[i + 1] == '/') { tk = TokKind.IDIV; adv = 2; }
                else tk = TokKind.SLASH;
                break;
            case '~':
                if (i + 1 < len && src[i + 1] == '=') { tk = TokKind.NE; adv = 2; }
                else tk = TokKind.TILDE;
                break;
            case '=':
                if (i + 1 < len && src[i + 1] == '=') { tk = TokKind.EQ; adv = 2; }
                else tk = TokKind.ASSIGN;
                break;
            case '<':
                if (i + 1 < len && src[i + 1] == '=') { tk = TokKind.LE; adv = 2; }
                else if (i + 1 < len && src[i + 1] == '<') { tk = TokKind.SHL; adv = 2; }
                else tk = TokKind.LT;
                break;
            case '>':
                if (i + 1 < len && src[i + 1] == '=') { tk = TokKind.GE; adv = 2; }
                else if (i + 1 < len && src[i + 1] == '>') { tk = TokKind.SHR; adv = 2; }
                else tk = TokKind.GT;
                break;
            case ':':
                if (i + 1 < len && src[i + 1] == ':') { tk = TokKind.DBLCOLON; adv = 2; }
                else tk = TokKind.COLON;
                break;
            case '.':
                if (i + 2 < len && src[i + 1] == '.' && src[i + 2] == '.') { tk = TokKind.DOTDOTDOT; adv = 3; }
                else if (i + 1 < len && src[i + 1] == '.') { tk = TokKind.DOTDOT; adv = 2; }
                else tk = TokKind.DOT;
                break;
            default:
                ls.lexErrors++;
                tk = TokKind.ERR;
                break;
        }
        ls.tokens[ls.count++] = Token(tk, 0, 0, 0, line, 0);
        i += adv;
    }

    ls.tokens[ls.count++] = Token(TokKind.EOF, 0, 0, 0, line, 0);
}
