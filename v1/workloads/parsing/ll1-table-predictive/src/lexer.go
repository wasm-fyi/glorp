package main

const MaxTokens = 1024

type Token struct {
	Kind uint16
	Val  int32
	Hash uint32
	Line uint16
}

type TokenStream struct {
	Buf [MaxTokens]Token
	Len int
}

func isAlpha(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

func isDigit(c byte) bool {
	return c >= '0' && c <= '9'
}

func fnv32(b []byte) uint32 {
	h := uint32(2166136261)
	for _, c := range b {
		h ^= uint32(c)
		h *= 16777619
	}
	return h
}

func (ts *TokenStream) Lex(src []byte) int {
	ts.Len = 0
	line := uint16(1)
	i := 0
	n := len(src)
	for i < n && ts.Len < MaxTokens-1 {
		c := src[i]
		if c == ' ' || c == '\t' || c == '\r' {
			i++
			continue
		}
		if c == '\n' {
			line++
			i++
			continue
		}
		if c == '/' && i+1 < n && src[i+1] == '/' {
			i += 2
			for i < n && src[i] != '\n' {
				i++
			}
			continue
		}
		if isAlpha(c) {
			start := i
			i++
			for i < n && (isAlpha(src[i]) || isDigit(src[i])) {
				i++
			}
			word := src[start:i]
			kind := T_IDENT
			switch string(word) {
			case "let":
				kind = T_LET
			case "fn":
				kind = T_FN
			case "if":
				kind = T_IF
			case "else":
				kind = T_ELSE
			case "return":
				kind = T_RETURN
			}
			ts.Buf[ts.Len] = Token{Kind: kind, Hash: fnv32(word), Line: line}
			ts.Len++
			continue
		}
		if isDigit(c) {
			val := int32(0)
			for i < n && isDigit(src[i]) {
				val = val*10 + int32(src[i]-'0')
				i++
			}
			ts.Buf[ts.Len] = Token{Kind: T_NUM, Val: val, Line: line}
			ts.Len++
			continue
		}
		kind := T_ERR
		adv := 1
		switch c {
		case '(':
			kind = T_LPAREN
		case ')':
			kind = T_RPAREN
		case '{':
			kind = T_LBRACE
		case '}':
			kind = T_RBRACE
		case ',':
			kind = T_COMMA
		case ';':
			kind = T_SEMI
		case '+':
			kind = T_PLUS
		case '-':
			kind = T_MINUS
		case '*':
			kind = T_STAR
		case '/':
			kind = T_SLASH
		case '<':
			kind = T_LT
		case '!':
			kind = T_BANG
		case '=':
			if i+1 < n && src[i+1] == '=' {
				kind = T_EQEQ
				adv = 2
			} else {
				kind = T_ASSIGN
			}
		}
		ts.Buf[ts.Len] = Token{Kind: kind, Line: line}
		ts.Len++
		i += adv
	}
	ts.Buf[ts.Len] = Token{Kind: T_EOF, Line: line}
	ts.Len++
	return ts.Len
}
