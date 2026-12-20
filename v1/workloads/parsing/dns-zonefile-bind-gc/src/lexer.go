package main

type TokKind uint8

const (
	TokEOF TokKind = iota
	TokIdent
	TokQuoted
	TokNewline
)

type Token struct {
	Kind      TokKind
	Off       uint32
	Len       uint32
	Indented  bool
}

const (
	MaxTokens   = 4096
	LexPoolSize = 65536
)

type ZoneLexer struct {
	src        []byte
	pos        int
	parenDepth int
	lineStart  bool
	tokPool    [LexPoolSize]byte
	poolLen    uint32
	tokens     [MaxTokens]Token
	tokCount   int
}

func (l *ZoneLexer) Reset(src []byte) {
	l.src = src
	l.pos = 0
	l.parenDepth = 0
	l.lineStart = true
	l.poolLen = 0
	l.tokCount = 0
}

func isHSpace(b byte) bool {
	return b == ' ' || b == '\t'
}

func (l *ZoneLexer) pushByte(b byte) {
	if l.poolLen < LexPoolSize {
		l.tokPool[l.poolLen] = b
		l.poolLen++
	}
}

func (l *ZoneLexer) decodeEscape() (byte, bool) {
	if l.pos >= len(l.src) {
		return '\\', false
	}
	ch := l.src[l.pos]
	// RFC 1035 \DDD three-digit decimal byte escape
	if ch >= '0' && ch <= '9' && l.pos+2 < len(l.src) {
		d1 := l.src[l.pos+1]
		d2 := l.src[l.pos+2]
		if d1 >= '0' && d1 <= '9' && d2 >= '0' && d2 <= '9' {
			val := int(ch-'0')*100 + int(d1-'0')*10 + int(d2-'0')
			l.pos += 3
			if val > 255 {
				val = 255
			}
			return byte(val), true
		}
	}
	l.pos++
	return ch, true
}

func (l *ZoneLexer) Tokenize() bool {
	for l.pos < len(l.src) {
		indented := false
		if l.lineStart {
			for l.pos < len(l.src) && isHSpace(l.src[l.pos]) {
				indented = true
				l.pos++
			}
		} else {
			for l.pos < len(l.src) && isHSpace(l.src[l.pos]) {
				l.pos++
			}
		}
		if l.pos >= len(l.src) {
			break
		}

		ch := l.src[l.pos]
		if ch == ';' {
			for l.pos < len(l.src) && l.src[l.pos] != '\n' {
				l.pos++
			}
			continue
		}
		if ch == '\r' {
			l.pos++
			continue
		}
		if ch == '\n' {
			l.pos++
			if l.parenDepth == 0 {
				if l.tokCount < MaxTokens && (l.tokCount == 0 || l.tokens[l.tokCount-1].Kind != TokNewline) {
					l.tokens[l.tokCount] = Token{Kind: TokNewline}
					l.tokCount++
				}
				l.lineStart = true
			} else {
				l.lineStart = false
			}
			continue
		}
		if ch == '(' {
			l.parenDepth++
			l.pos++
			l.lineStart = false
			continue
		}
		if ch == ')' {
			if l.parenDepth == 0 {
				return false
			}
			l.parenDepth--
			l.pos++
			l.lineStart = false
			continue
		}

		l.lineStart = false
		off := l.poolLen
		if ch == '"' {
			l.pos++
			closed := false
			for l.pos < len(l.src) {
				c := l.src[l.pos]
				if c == '"' {
					l.pos++
					closed = true
					break
				}
				if c == '\\' {
					l.pos++
					esc, ok := l.decodeEscape()
					if !ok {
						return false
					}
					l.pushByte(esc)
					continue
				}
				l.pushByte(c)
				l.pos++
			}
			if !closed {
				return false
			}
			if l.tokCount < MaxTokens {
				l.tokens[l.tokCount] = Token{
					Kind:     TokQuoted,
					Off:      off,
					Len:      l.poolLen - off,
					Indented: indented,
				}
				l.tokCount++
			}
			continue
		}

		// Unquoted token
		for l.pos < len(l.src) {
			c := l.src[l.pos]
			if isHSpace(c) || c == '\r' || c == '\n' || c == ';' || c == '(' || c == ')' || c == '"' {
				break
			}
			if c == '\\' {
				l.pos++
				esc, ok := l.decodeEscape()
				if !ok {
					return false
				}
				l.pushByte(esc)
				continue
			}
			l.pushByte(c)
			l.pos++
		}
		if l.tokCount < MaxTokens {
			l.tokens[l.tokCount] = Token{
				Kind:     TokIdent,
				Off:      off,
				Len:      l.poolLen - off,
				Indented: indented,
			}
			l.tokCount++
		}
	}
	return l.parenDepth == 0
}

func (l *ZoneLexer) TokBytes(t Token) []byte {
	return l.tokPool[t.Off : t.Off+t.Len]
}
