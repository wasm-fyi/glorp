package main

import (
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"unicode/utf8"
)

type TransformID uint8

const (
	TNone TransformID = iota
	TLowercase
	TUrlDecode
	TUrlDecodeUni
	THtmlEntityDecode
	TCmdLine
	TNormalizePath
	TNormalizePathWin
	TCompressWhitespace
	TRemoveWhitespace
	TRemoveNulls
	TRemoveComments
	TReplaceComments
	TJsDecode
	TBase64Decode
	THexDecode
	TUtf8ToUnicode
)

const MaxWorkspaceCap = 8192

// TransformWorkspace provides reusable double-buffered byte arenas for
// chaining ModSecurity/Coraza transformations without heap churn.
type TransformWorkspace struct {
	bufA   [MaxWorkspaceCap]byte
	bufB   [MaxWorkspaceCap]byte
	aux    [MaxWorkspaceCap]byte
	curLen int
	useB   bool
}

func (w *TransformWorkspace) Load(src []byte) []byte {
	n := len(src)
	if n > MaxWorkspaceCap {
		n = MaxWorkspaceCap
	}
	copy(w.bufA[:n], src[:n])
	w.curLen = n
	w.useB = false
	return w.bufA[:n]
}

func (w *TransformWorkspace) Current() []byte {
	if w.useB {
		return w.bufB[:w.curLen]
	}
	return w.bufA[:w.curLen]
}

func (w *TransformWorkspace) nextBuf() ([]byte, []byte) {
	if w.useB {
		return w.bufB[:w.curLen], w.bufA[:MaxWorkspaceCap]
	}
	return w.bufA[:w.curLen], w.bufB[:MaxWorkspaceCap]
}

func (w *TransformWorkspace) commit(n int) []byte {
	w.useB = !w.useB
	if n > MaxWorkspaceCap {
		n = MaxWorkspaceCap
	}
	w.curLen = n
	return w.Current()
}

// ApplyChain executes an ordered sequence of transformations, returning
// the transformed slice and a count of transforms that mutated the payload.
func (w *TransformWorkspace) ApplyChain(src []byte, chain []TransformID) ([]byte, int) {
	cur := w.Load(src)
	changedCount := 0
	for _, tid := range chain {
		if tid == TNone {
			continue
		}
		var changed bool
		cur, changed = w.ApplyOne(tid)
		if changed {
			changedCount++
		}
	}
	return cur, changedCount
}

func (w *TransformWorkspace) ApplyOne(tid TransformID) ([]byte, bool) {
	in, out := w.nextBuf()
	var n int
	var changed bool
	switch tid {
	case TLowercase:
		n, changed = tfLowercase(in, out)
	case TUrlDecode:
		n, changed = tfUrlDecode(in, out, false)
	case TUrlDecodeUni:
		n, changed = tfUrlDecode(in, out, true)
	case THtmlEntityDecode:
		n, changed = tfHtmlEntityDecode(in, out)
	case TCmdLine:
		n, changed = tfCmdLine(in, out)
	case TNormalizePath:
		n, changed = tfNormalizePath(in, out, false)
	case TNormalizePathWin:
		n, changed = tfNormalizePath(in, out, true)
	case TCompressWhitespace:
		n, changed = tfCompressWhitespace(in, out)
	case TRemoveWhitespace:
		n, changed = tfRemoveWhitespace(in, out)
	case TRemoveNulls:
		n, changed = tfRemoveNulls(in, out)
	case TRemoveComments:
		n, changed = tfRemoveComments(in, out, false)
	case TReplaceComments:
		n, changed = tfRemoveComments(in, out, true)
	case TJsDecode:
		n, changed = tfJsDecode(in, out)
	case TBase64Decode:
		n, changed = tfBase64Decode(in, out, w.aux[:])
	case THexDecode:
		n, changed = tfHexDecode(in, out)
	case TUtf8ToUnicode:
		n, changed = tfUtf8ToUnicode(in, out)
	default:
		return in, false
	}
	if !changed {
		return in, false
	}
	return w.commit(n), true
}

func hexVal(b byte) (byte, bool) {
	switch {
	case b >= '0' && b <= '9':
		return b - '0', true
	case b >= 'a' && b <= 'f':
		return b - 'a' + 10, true
	case b >= 'A' && b <= 'F':
		return b - 'A' + 10, true
	default:
		return 0, false
	}
}

func isAsciiSpace(b byte) bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == '\f' || b == '\v'
}

func tfLowercase(in, out []byte) (int, bool) {
	changed := false
	for i, b := range in {
		if b >= 'A' && b <= 'Z' {
			out[i] = b + 32
			changed = true
		} else {
			out[i] = b
		}
	}
	return len(in), changed
}

// tfUrlDecode implements Coraza's urlDecode and urlDecodeUni (%XX, +, and IIS %uXXXX).
func tfUrlDecode(in, out []byte, uni bool) (int, bool) {
	n := len(in)
	w := 0
	changed := false
	for i := 0; i < n && w < len(out); {
		b := in[i]
		if b == '+' {
			out[w] = ' '
			w++
			i++
			changed = true
			continue
		}
		if b == '%' {
			if uni && i+5 < n && (in[i+1] == 'u' || in[i+1] == 'U') {
				h0, ok0 := hexVal(in[i+2])
				h1, ok1 := hexVal(in[i+3])
				h2, ok2 := hexVal(in[i+4])
				h3, ok3 := hexVal(in[i+5])
				if ok0 && ok1 && ok2 && ok3 {
					cp := (uint32(h0) << 12) | (uint32(h1) << 8) | (uint32(h2) << 4) | uint32(h3)
					// Fullwidth ASCII mapping (FF01..FF5E -> 21..7E) per ModSecurity urlDecodeUni
					if cp >= 0xFF01 && cp <= 0xFF5E {
						out[w] = byte(cp - 0xFEE0)
						w++
					} else if cp <= 0xFF {
						out[w] = byte(cp)
						w++
					} else if w+4 <= len(out) {
						w += utf8.EncodeRune(out[w:], rune(cp))
					}
					i += 6
					changed = true
					continue
				}
			}
			if i+2 < n {
				hi, ok1 := hexVal(in[i+1])
				lo, ok2 := hexVal(in[i+2])
				if ok1 && ok2 {
					out[w] = (hi << 4) | lo
					w++
					i += 3
					changed = true
					continue
				}
			}
		}
		out[w] = b
		w++
		i++
	}
	return w, changed
}

type htmlNamedEntity struct {
	name string
	ch   byte
}

var htmlEntities = [...]htmlNamedEntity{
	{"quot", '"'},
	{"apos", '\''},
	{"amp", '&'},
	{"lt", '<'},
	{"gt", '>'},
	{"nbsp", ' '},
	{"tab", '\t'},
	{"newline", '\n'},
	{"colon", ':'},
	{"sol", '/'},
	{"bsol", '\\'},
	{"lpar", '('},
	{"rpar", ')'},
	{"semi", ';'},
	{"equals", '='},
	{"commat", '@'},
	{"lcub", '{'},
	{"rcub", '}'},
	{"lsqb", '['},
	{"rsqb", ']'},
	{"dollar", '$'},
	{"excl", '!'},
	{"num", '#'},
	{"percnt", '%'},
	{"ast", '*'},
	{"plus", '+'},
	{"comma", ','},
	{"period", '.'},
	{"quest", '?'},
	{"grave", '`'},
	{"vert", '|'},
	{"tilde", '~'},
}

// tfHtmlEntityDecode decodes decimal (&#60;), hex (&#x3c;), and named (&lt;) HTML entities,
// including ModSecurity-compatible missing-semicolon evasion variants.
func tfHtmlEntityDecode(in, out []byte) (int, bool) {
	n := len(in)
	w := 0
	changed := false
	for i := 0; i < n && w < len(out); {
		if in[i] != '&' || i+2 >= n {
			out[w] = in[i]
			w++
			i++
			continue
		}
		if in[i+1] == '#' {
			j := i + 2
			var cp uint32
			digits := 0
			if j < n && (in[j] == 'x' || in[j] == 'X') {
				j++
				for j < n && digits < 8 {
					hv, ok := hexVal(in[j])
					if !ok {
						break
					}
					cp = (cp << 4) | uint32(hv)
					j++
					digits++
				}
			} else {
				for j < n && digits < 10 && in[j] >= '0' && in[j] <= '9' {
					cp = cp*10 + uint32(in[j]-'0')
					j++
					digits++
				}
			}
			if digits > 0 {
				if j < n && in[j] == ';' {
					j++
				}
				if cp > 0 && cp <= 0xFF {
					out[w] = byte(cp)
					w++
				} else if cp <= 0x10FFFF && w+4 <= len(out) {
					w += utf8.EncodeRune(out[w:], rune(cp))
				}
				i = j
				changed = true
				continue
			}
		} else {
			// Named entity scan up to 10 ASCII letters
			j := i + 1
			for j < n && j-i <= 10 && ((in[j] >= 'a' && in[j] <= 'z') || (in[j] >= 'A' && in[j] <= 'Z')) {
				j++
			}
			if j > i+1 {
				matched := false
				var tok [10]byte
				tlen := j - (i + 1)
				for k := 0; k < tlen; k++ {
					c := in[i+1+k]
					if c >= 'A' && c <= 'Z' {
						c += 32
					}
					tok[k] = c
				}
				for _, ent := range htmlEntities {
					if len(ent.name) == tlen {
						eq := true
						for k := 0; k < tlen; k++ {
							if tok[k] != ent.name[k] {
								eq = false
								break
							}
						}
						if eq {
							out[w] = ent.ch
							w++
							i = j
							if i < n && in[i] == ';' {
								i++
							}
							matched = true
							changed = true
							break
						}
					}
				}
				if matched {
					continue
				}
			}
		}
		out[w] = in[i]
		w++
		i++
	}
	return w, changed
}

// tfCmdLine implements the OWASP ModSecurity/Coraza t:cmdLine transformation:
// - deletes \, ", ', ^
// - deletes spaces before / or (
// - replaces , and ; with a single space
// - replaces multiple spaces/tabs/newlines with a single space
// - converts all ASCII letters to lowercase
func tfCmdLine(in, out []byte) (int, bool) {
	w := 0
	space := false
	changed := false
	for i := 0; i < len(in) && w < len(out); i++ {
		c := in[i]
		switch c {
		case '"', '\'', '\\', '^':
			changed = true
			continue
		case ' ', '\t', '\n', '\r', '\f', '\v', ',', ';':
			if !space {
				out[w] = ' '
				w++
				space = true
			}
			if c != ' ' || space {
				changed = true
			}
		case '/', '(':
			if space && w > 0 {
				w--
				changed = true
			}
			space = false
			out[w] = c
			w++
		default:
			if c >= 'A' && c <= 'Z' {
				c += 32
				changed = true
			}
			space = false
			out[w] = c
			w++
		}
	}
	if !changed && w == len(in) {
		return w, false
	}
	return w, true
}

// tfNormalizePath resolves redundant slashes, /./, and /../ segments.
// When win=true, backslashes are first converted to forward slashes.
func tfNormalizePath(in, out []byte, win bool) (int, bool) {
	n := len(in)
	w := 0
	changed := false
	for i := 0; i < n && w < len(out); i++ {
		c := in[i]
		if win && c == '\\' {
			c = '/'
			changed = true
		}
		if c == '/' {
			// Collapse consecutive slashes
			if w > 0 && out[w-1] == '/' {
				changed = true
				continue
			}
			// Check for /./
			if w >= 2 && out[w-1] == '.' && out[w-2] == '/' {
				w--
				changed = true
				continue
			}
			// Check for /../
			if w >= 3 && out[w-1] == '.' && out[w-2] == '.' && out[w-3] == '/' {
				// Pop parent segment
				p := w - 4
				for p >= 0 && out[p] != '/' {
					p--
				}
				if p >= 0 {
					w = p + 1
				} else {
					w = 1
					out[0] = '/'
				}
				changed = true
				continue
			}
		}
		out[w] = c
		w++
	}
	// Handle trailing /. or /..
	if w >= 2 && out[w-1] == '.' && out[w-2] == '/' {
		w--
		changed = true
	} else if w >= 3 && out[w-1] == '.' && out[w-2] == '.' && out[w-3] == '/' {
		p := w - 4
		for p >= 0 && out[p] != '/' {
			p--
		}
		if p >= 0 {
			w = p + 1
		} else {
			w = 1
			out[0] = '/'
		}
		changed = true
	}
	return w, changed
}

func tfCompressWhitespace(in, out []byte) (int, bool) {
	w := 0
	inSpace := false
	changed := false
	for _, b := range in {
		if isAsciiSpace(b) {
			if !inSpace {
				out[w] = ' '
				w++
				inSpace = true
				if b != ' ' {
					changed = true
				}
			} else {
				changed = true
			}
		} else {
			inSpace = false
			out[w] = b
			w++
		}
	}
	return w, changed
}

func tfRemoveWhitespace(in, out []byte) (int, bool) {
	w := 0
	changed := false
	for _, b := range in {
		if isAsciiSpace(b) || b == 0x00 || b == 0xa0 {
			changed = true
			continue
		}
		out[w] = b
		w++
	}
	return w, changed
}

func tfRemoveNulls(in, out []byte) (int, bool) {
	w := 0
	changed := false
	for _, b := range in {
		if b == 0 {
			changed = true
			continue
		}
		out[w] = b
		w++
	}
	return w, changed
}

// tfRemoveComments strips C/SQL block comments (/* ... */), SQL line comments (--),
// hash comments (#), and HTML comments (<!-- ... -->).
func tfRemoveComments(in, out []byte, replaceWithSpace bool) (int, bool) {
	n := len(in)
	w := 0
	changed := false
	inComment := false
	for i := 0; i < n && w < len(out); {
		if !inComment {
			if in[i] == '/' && i+1 < n && in[i+1] == '*' {
				inComment = true
				changed = true
				if replaceWithSpace {
					out[w] = ' '
					w++
				}
				i += 2
				continue
			}
			if in[i] == '<' && i+3 < n && in[i+1] == '!' && in[i+2] == '-' && in[i+3] == '-' {
				changed = true
				i += 4
				for i+2 < n && !(in[i] == '-' && in[i+1] == '-' && in[i+2] == '>') {
					i++
				}
				if i+2 < n {
					i += 3
				}
				if replaceWithSpace && w < len(out) {
					out[w] = ' '
					w++
				}
				continue
			}
			if in[i] == '-' && i+1 < n && in[i+1] == '-' {
				changed = true
				for i < n && in[i] != '\n' {
					i++
				}
				if replaceWithSpace && w < len(out) {
					out[w] = ' '
					w++
				}
				continue
			}
			out[w] = in[i]
			w++
			i++
		} else {
			if in[i] == '*' && i+1 < n && in[i+1] == '/' {
				inComment = false
				i += 2
				continue
			}
			i++
		}
	}
	return w, changed
}

// tfJsDecode decodes JavaScript escape sequences (\uXXXX, \xXX, \n, \r, \t, \', \", \\, octal).
func tfJsDecode(in, out []byte) (int, bool) {
	n := len(in)
	w := 0
	changed := false
	for i := 0; i < n && w < len(out); {
		if in[i] != '\\' || i+1 >= n {
			out[w] = in[i]
			w++
			i++
			continue
		}
		nxt := in[i+1]
		switch nxt {
		case 'u', 'U':
			if i+5 < n {
				h0, ok0 := hexVal(in[i+2])
				h1, ok1 := hexVal(in[i+3])
				h2, ok2 := hexVal(in[i+4])
				h3, ok3 := hexVal(in[i+5])
				if ok0 && ok1 && ok2 && ok3 {
					cp := (uint32(h0) << 12) | (uint32(h1) << 8) | (uint32(h2) << 4) | uint32(h3)
					if cp <= 0xFF {
						out[w] = byte(cp)
						w++
					} else if w+4 <= len(out) {
						w += utf8.EncodeRune(out[w:], rune(cp))
					}
					i += 6
					changed = true
					continue
				}
			}
		case 'x', 'X':
			if i+3 < n {
				hi, ok1 := hexVal(in[i+2])
				lo, ok2 := hexVal(in[i+3])
				if ok1 && ok2 {
					out[w] = (hi << 4) | lo
					w++
					i += 4
					changed = true
					continue
				}
			}
		case 'n':
			out[w] = '\n'
			w++
			i += 2
			changed = true
			continue
		case 'r':
			out[w] = '\r'
			w++
			i += 2
			changed = true
			continue
		case 't':
			out[w] = '\t'
			w++
			i += 2
			changed = true
			continue
		case '\\', '\'', '"', '/':
			out[w] = nxt
			w++
			i += 2
			changed = true
			continue
		}
		// Octal escape \0..\377
		if nxt >= '0' && nxt <= '7' {
			val := uint32(nxt - '0')
			j := i + 2
			for k := 0; k < 2 && j < n && in[j] >= '0' && in[j] <= '7'; k++ {
				val = val*8 + uint32(in[j]-'0')
				j++
			}
			out[w] = byte(val & 0xFF)
			w++
			i = j
			changed = true
			continue
		}
		out[w] = nxt
		w++
		i += 2
		changed = true
	}
	return w, changed
}

func tfBase64Decode(in, out, scratch []byte) (int, bool) {
	// Strip whitespace into scratch before decoding with stdlib encoding/base64
	k := 0
	for _, b := range in {
		if isAsciiSpace(b) {
			continue
		}
		if k < len(scratch) {
			scratch[k] = b
			k++
		}
	}
	if k < 4 {
		return len(in), false
	}
	// Pad to multiple of 4
	for k%4 != 0 && k < len(scratch) {
		scratch[k] = '='
		k++
	}
	n, err := base64.StdEncoding.Decode(out, scratch[:k])
	if err != nil && n == 0 {
		return len(in), false
	}
	if n == 0 || bytes.Equal(in, out[:n]) {
		return len(in), false
	}
	return n, true
}

func tfHexDecode(in, out []byte) (int, bool) {
	if len(in) < 2 || len(in)%2 != 0 {
		return len(in), false
	}
	n, err := hex.Decode(out, in)
	if err != nil || n == 0 {
		return len(in), false
	}
	return n, true
}

func tfUtf8ToUnicode(in, out []byte) (int, bool) {
	const hexChars = "0123456789abcdef"
	w := 0
	changed := false
	for i := 0; i < len(in) && w < len(out); {
		if in[i] < 0x80 {
			out[w] = in[i]
			w++
			i++
			continue
		}
		r, sz := utf8.DecodeRune(in[i:])
		if sz <= 1 || r == utf8.RuneError {
			out[w] = in[i]
			w++
			i++
			continue
		}
		if w+6 <= len(out) {
			out[w] = '%'
			out[w+1] = 'u'
			out[w+2] = hexChars[(r>>12)&0xF]
			out[w+3] = hexChars[(r>>8)&0xF]
			out[w+4] = hexChars[(r>>4)&0xF]
			out[w+5] = hexChars[r&0xF]
			w += 6
			changed = true
		}
		i += sz
	}
	return w, changed
}
