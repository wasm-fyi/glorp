package main

const MaxTokens = 16384

type LexResult struct {
	Tokens          [MaxTokens]Token
	Count           int
	TemplatePairs   uint32
	SplitShiftRight uint32
	CommentDepthMax uint32
	Errors          uint32
}

var gLex LexResult

func isIdentStart(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

func isIdentCont(c byte) bool {
	return isIdentStart(c) || (c >= '0' && c <= '9')
}

func isDigit(c byte) bool {
	return c >= '0' && c <= '9'
}

func hexVal(c byte) int {
	if c >= '0' && c <= '9' {
		return int(c - '0')
	}
	if c >= 'a' && c <= 'f' {
		return int(c-'a') + 10
	}
	if c >= 'A' && c <= 'F' {
		return int(c-'A') + 10
	}
	return -1
}

func pow10Float(exp int) float64 {
	if exp == 0 {
		return 1.0
	}
	neg := exp < 0
	if neg {
		exp = -exp
	}
	res := 1.0
	base := 10.0
	for exp > 0 {
		if exp&1 != 0 {
			res *= base
		}
		base *= base
		exp >>= 1
	}
	if neg {
		return 1.0 / res
	}
	return res
}

func pow2Float(exp int) float64 {
	if exp == 0 {
		return 1.0
	}
	neg := exp < 0
	if neg {
		exp = -exp
	}
	res := 1.0
	base := 2.0
	for exp > 0 {
		if exp&1 != 0 {
			res *= base
		}
		base *= base
		exp >>= 1
	}
	if neg {
		return 1.0 / res
	}
	return res
}

func (out *LexResult) emit(tok Token) {
	if out.Count < MaxTokens-1 {
		out.Tokens[out.Count] = tok
		out.Count++
	}
}

func (lex *LexResult) insertTokenAt(idx int, tok Token) {
	if lex.Count >= MaxTokens-1 {
		return
	}
	for j := lex.Count; j > idx; j-- {
		lex.Tokens[j] = lex.Tokens[j-1]
	}
	lex.Tokens[idx] = tok
	lex.Count++
}

func lexWGSL(src []byte, out *LexResult) {
	initKeywordPerfectHash()
	out.Count = 0
	out.TemplatePairs = 0
	out.SplitShiftRight = 0
	out.CommentDepthMax = 0
	out.Errors = 0

	n := uint32(len(src))
	i := uint32(0)
	line := uint32(1)

	for i < n {
		c := src[i]
		// Skip whitespace
		if c == ' ' || c == '\t' || c == '\r' {
			i++
			continue
		}
		if c == '\n' {
			line++
			i++
			continue
		}
		// Comments: // line comment and nested /* /* ... */ */ block comments (WGSL §3.2)
		if c == '/' && i+1 < n {
			next := src[i+1]
			if next == '/' {
				i += 2
				for i < n && src[i] != '\n' {
					i++
				}
				continue
			}
			if next == '*' {
				i += 2
				depth := uint32(1)
				if depth > out.CommentDepthMax {
					out.CommentDepthMax = depth
				}
				for i < n && depth > 0 {
					if src[i] == '\n' {
						line++
						i++
					} else if src[i] == '/' && i+1 < n && src[i+1] == '*' {
						depth++
						if depth > out.CommentDepthMax {
							out.CommentDepthMax = depth
						}
						i += 2
					} else if src[i] == '*' && i+1 < n && src[i+1] == '/' {
						depth--
						i += 2
					} else {
						i++
					}
				}
				if depth != 0 {
					out.Errors++
				}
				continue
			}
		}

		start := i
		// Identifiers and keywords
		if isIdentStart(c) {
			i++
			for i < n && isIdentCont(src[i]) {
				i++
			}
			kind := lookupKeyword(src, start, i)
			out.emit(Token{Kind: kind, Start: start, End: i, Line: line})
			continue
		}

		// Numeric literals (decimal/hex integers and floats, including .5f and 0x1.8p+2)
		if isDigit(c) || (c == '.' && i+1 < n && isDigit(src[i+1])) {
			tok := scanNumber(src, &i, line)
			out.emit(tok)
			continue
		}

		// Operators & punctuation
		switch c {
		case '(':
			i++
			out.emit(Token{Kind: TokLParen, Start: start, End: i, Line: line})
		case ')':
			i++
			out.emit(Token{Kind: TokRParen, Start: start, End: i, Line: line})
		case '{':
			i++
			out.emit(Token{Kind: TokLBrace, Start: start, End: i, Line: line})
		case '}':
			i++
			out.emit(Token{Kind: TokRBrace, Start: start, End: i, Line: line})
		case '[':
			i++
			out.emit(Token{Kind: TokLBracket, Start: start, End: i, Line: line})
		case ']':
			i++
			out.emit(Token{Kind: TokRBracket, Start: start, End: i, Line: line})
		case ',':
			i++
			out.emit(Token{Kind: TokComma, Start: start, End: i, Line: line})
		case '.':
			i++
			out.emit(Token{Kind: TokDot, Start: start, End: i, Line: line})
		case ';':
			i++
			out.emit(Token{Kind: TokSemicolon, Start: start, End: i, Line: line})
		case ':':
			i++
			out.emit(Token{Kind: TokColon, Start: start, End: i, Line: line})
		case '@':
			i++
			out.emit(Token{Kind: TokAt, Start: start, End: i, Line: line})
		case '~':
			i++
			out.emit(Token{Kind: TokTilde, Start: start, End: i, Line: line})
		case '+':
			if i+1 < n && src[i+1] == '+' {
				i += 2
				out.emit(Token{Kind: TokPlusPlus, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokPlusAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokPlus, Start: start, End: i, Line: line})
			}
		case '-':
			if i+1 < n && src[i+1] == '>' {
				i += 2
				out.emit(Token{Kind: TokArrow, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '-' {
				i += 2
				out.emit(Token{Kind: TokMinusMinus, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokMinusAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokMinus, Start: start, End: i, Line: line})
			}
		case '*':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokStarAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokStar, Start: start, End: i, Line: line})
			}
		case '/':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokSlashAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokSlash, Start: start, End: i, Line: line})
			}
		case '%':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokPercentAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokPercent, Start: start, End: i, Line: line})
			}
		case '&':
			if i+1 < n && src[i+1] == '&' {
				i += 2
				out.emit(Token{Kind: TokAndAnd, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokAndAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokAmp, Start: start, End: i, Line: line})
			}
		case '|':
			if i+1 < n && src[i+1] == '|' {
				i += 2
				out.emit(Token{Kind: TokOrOr, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokOrAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokPipe, Start: start, End: i, Line: line})
			}
		case '^':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokXorAssign, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokCaret, Start: start, End: i, Line: line})
			}
		case '!':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokBangEq, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokBang, Start: start, End: i, Line: line})
			}
		case '=':
			if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokEqEq, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokAssign, Start: start, End: i, Line: line})
			}
		case '<':
			if i+2 < n && src[i+1] == '<' && src[i+2] == '=' {
				i += 3
				out.emit(Token{Kind: TokShlAssign, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '<' {
				i += 2
				out.emit(Token{Kind: TokShl, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokLe, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokLt, Start: start, End: i, Line: line})
			}
		case '>':
			if i+2 < n && src[i+1] == '>' && src[i+2] == '=' {
				i += 3
				out.emit(Token{Kind: TokShrAssign, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '>' {
				i += 2
				out.emit(Token{Kind: TokShr, Start: start, End: i, Line: line})
			} else if i+1 < n && src[i+1] == '=' {
				i += 2
				out.emit(Token{Kind: TokGe, Start: start, End: i, Line: line})
			} else {
				i++
				out.emit(Token{Kind: TokGt, Start: start, End: i, Line: line})
			}
		default:
			i++
			out.Errors++
			out.emit(Token{Kind: TokError, Start: start, End: i, Line: line})
		}
	}

	out.emit(Token{Kind: TokEOF, Start: n, End: n, Line: line})

	// Run WGSL Template List Discovery (WGSL spec §3.9)
	disambiguateTemplates(out)
}

func scanNumber(src []byte, pos *uint32, line uint32) Token {
	n := uint32(len(src))
	i := *pos
	start := i

	// Hex integer or hex float (0x1.fp+3)
	if src[i] == '0' && i+1 < n && (src[i+1] == 'x' || src[i+1] == 'X') {
		i += 2
		var intVal uint64
		var fltVal float64
		isFloat := false
		for i < n {
			hv := hexVal(src[i])
			if hv < 0 {
				break
			}
			intVal = (intVal << 4) | uint64(hv)
			fltVal = fltVal*16.0 + float64(hv)
			i++
		}
		if i < n && src[i] == '.' {
			isFloat = true
			i++
			frac := 1.0 / 16.0
			for i < n {
				hv := hexVal(src[i])
				if hv < 0 {
					break
				}
				fltVal += float64(hv) * frac
				frac /= 16.0
				i++
			}
		}
		if i < n && (src[i] == 'p' || src[i] == 'P') {
			isFloat = true
			i++
			expSign := 1
			if i < n && src[i] == '-' {
				expSign = -1
				i++
			} else if i < n && src[i] == '+' {
				i++
			}
			exp := 0
			for i < n && isDigit(src[i]) {
				exp = exp*10 + int(src[i]-'0')
				i++
			}
			fltVal *= pow2Float(expSign * exp)
		}
		kind := TokIntLit
		if isFloat {
			kind = TokFloatLit
		}
		if i < n {
			switch src[i] {
			case 'u':
				kind = TokUintLit
				i++
			case 'i':
				kind = TokIntLit
				i++
			case 'f':
				kind = TokFloatLit
				isFloat = true
				i++
			case 'h':
				kind = TokHalfLit
				isFloat = true
				i++
			}
		}
		*pos = i
		return Token{Kind: kind, Start: start, End: i, Line: line, UintVal: intVal, FloatVal: fltVal}
	}

	// Decimal integer or float
	var intVal uint64
	var fltVal float64
	isFloat := false
	for i < n && isDigit(src[i]) {
		d := src[i] - '0'
		intVal = intVal*10 + uint64(d)
		fltVal = fltVal*10.0 + float64(d)
		i++
	}
	if i < n && src[i] == '.' {
		isFloat = true
		i++
		frac := 0.1
		for i < n && isDigit(src[i]) {
			d := src[i] - '0'
			fltVal += float64(d) * frac
			frac *= 0.1
			i++
		}
	}
	if i < n && (src[i] == 'e' || src[i] == 'E') {
		isFloat = true
		i++
		expSign := 1
		if i < n && src[i] == '-' {
			expSign = -1
			i++
		} else if i < n && src[i] == '+' {
			i++
		}
		exp := 0
		for i < n && isDigit(src[i]) {
			exp = exp*10 + int(src[i]-'0')
			i++
		}
		fltVal *= pow10Float(expSign * exp)
	}
	kind := TokIntLit
	if isFloat {
		kind = TokFloatLit
	}
	if i < n {
		switch src[i] {
		case 'u':
			kind = TokUintLit
			i++
		case 'i':
			kind = TokIntLit
			i++
		case 'f':
			kind = TokFloatLit
			i++
		case 'h':
			kind = TokHalfLit
			i++
		}
	}
	*pos = i
	return Token{Kind: kind, Start: start, End: i, Line: line, UintVal: intVal, FloatVal: fltVal}
}

type pendingTemplate struct {
	tokIdx int
	depth  int
}

var gTmplStack [64]pendingTemplate

// disambiguateTemplates implements the official WGSL §3.9 Template List Discovery algorithm.
// Resolves `<` / `>` into TokTemplateStart / TokTemplateEnd and splits `>>` / `>=` / `>>=`
// when closing nested templates such as `array<vec4<f32>>` or `var<storage, read_write>`.
func disambiguateTemplates(lex *LexResult) {
	sp := 0
	nestDepth := 0

	i := 0
	for i < lex.Count {
		tok := lex.Tokens[i]
		switch tok.Kind {
		case TokLt:
			if i > 0 && lex.Tokens[i-1].Kind.CanPrecedeTemplate() {
				if sp < len(gTmplStack) {
					gTmplStack[sp] = pendingTemplate{tokIdx: i, depth: nestDepth}
					sp++
				}
			}
		case TokGt:
			if sp > 0 && gTmplStack[sp-1].depth == nestDepth {
				openIdx := gTmplStack[sp-1].tokIdx
				sp--
				lex.Tokens[openIdx].Kind = TokTemplateStart
				lex.Tokens[i].Kind = TokTemplateEnd
				lex.TemplatePairs++
			}
		case TokShr: // `>>` may close 1 or 2 nested template lists!
			if sp > 0 && gTmplStack[sp-1].depth == nestDepth {
				openIdx := gTmplStack[sp-1].tokIdx
				sp--
				lex.Tokens[openIdx].Kind = TokTemplateStart
				firstEnd := Token{
					Kind:  TokTemplateEnd,
					Start: tok.Start,
					End:   tok.Start + 1,
					Line:  tok.Line,
				}
				secondGt := Token{
					Kind:  TokGt,
					Start: tok.Start + 1,
					End:   tok.End,
					Line:  tok.Line,
				}
				lex.Tokens[i] = firstEnd
				lex.insertTokenAt(i+1, secondGt)
				lex.TemplatePairs++
				lex.SplitShiftRight++
				// Next iteration visits i+1 (`secondGt`) which can close an outer template!
			}
		case TokGe: // `>=` after template (rare, e.g. `var<private> x = ...` or `a<b >=`)
			if sp > 0 && gTmplStack[sp-1].depth == nestDepth {
				openIdx := gTmplStack[sp-1].tokIdx
				sp--
				lex.Tokens[openIdx].Kind = TokTemplateStart
				lex.Tokens[i] = Token{
					Kind:  TokTemplateEnd,
					Start: tok.Start,
					End:   tok.Start + 1,
					Line:  tok.Line,
				}
				lex.insertTokenAt(i+1, Token{
					Kind:  TokAssign,
					Start: tok.Start + 1,
					End:   tok.End,
					Line:  tok.Line,
				})
				lex.TemplatePairs++
			}
		case TokShrAssign: // `>>=` splitting into `>` + `>=`
			if sp > 0 && gTmplStack[sp-1].depth == nestDepth {
				openIdx := gTmplStack[sp-1].tokIdx
				sp--
				lex.Tokens[openIdx].Kind = TokTemplateStart
				lex.Tokens[i] = Token{
					Kind:  TokTemplateEnd,
					Start: tok.Start,
					End:   tok.Start + 1,
					Line:  tok.Line,
				}
				lex.insertTokenAt(i+1, Token{
					Kind:  TokGe,
					Start: tok.Start + 1,
					End:   tok.End,
					Line:  tok.Line,
				})
				lex.TemplatePairs++
				lex.SplitShiftRight++
			}
		case TokLParen, TokLBracket:
			nestDepth++
		case TokRParen, TokRBracket:
			for sp > 0 && gTmplStack[sp-1].depth >= nestDepth {
				sp--
			}
			if nestDepth > 0 {
				nestDepth--
			}
		case TokAndAnd, TokOrOr, TokEqEq, TokBangEq:
			// Logical & equality operators break pending template candidates at the same depth
			for sp > 0 && gTmplStack[sp-1].depth == nestDepth {
				sp--
			}
		case TokSemicolon, TokLBrace, TokRBrace, TokColon:
			// Statement/block delimiters invalidate all pending candidates
			sp = 0
			nestDepth = 0
		}
		i++
	}
}
