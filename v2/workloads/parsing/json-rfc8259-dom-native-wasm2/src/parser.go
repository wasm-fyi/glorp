package main

func matchLit(src string, pos int, lit string) bool {
	if pos+len(lit) > len(src) {
		return false
	}
	for i := 0; i < len(lit); i++ {
		if src[pos+i] != lit[i] {
			return false
		}
	}
	return true
}

func (p *Parser) parseValue(depth int) (int32, bool) {
	if depth > MaxDepth {
		p.err = ErrMaxDepth
		return -1, false
	}
	p.skipWs()
	if p.pos >= len(p.src) {
		p.err = ErrUnexpectedEOF
		return -1, false
	}

	b := p.src[p.pos]
	switch b {
	case 'n':
		if !matchLit(p.src, p.pos, "null") {
			p.err = ErrInvalidSyntax
			return -1, false
		}
		p.pos += 4
		id, ok := p.arena.AllocNode(KindNull)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		return id, true

	case 't':
		if !matchLit(p.src, p.pos, "true") {
			p.err = ErrInvalidSyntax
			return -1, false
		}
		p.pos += 4
		id, ok := p.arena.AllocNode(KindTrue)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		return id, true

	case 'f':
		if !matchLit(p.src, p.pos, "false") {
			p.err = ErrInvalidSyntax
			return -1, false
		}
		p.pos += 5
		id, ok := p.arena.AllocNode(KindFalse)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		return id, true

	case '"':
		off, length, ok := p.parseStringIntoArena()
		if !ok {
			return -1, false
		}
		id, allocOK := p.arena.AllocNode(KindString)
		if !allocOK {
			p.err = ErrArenaFull
			return -1, false
		}
		p.arena.Nodes[id].StrOff = off
		p.arena.Nodes[id].StrLen = length
		return id, true

	case '[':
		p.pos++
		arrID, ok := p.arena.AllocNode(KindArray)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		p.skipWs()
		if p.pos < len(p.src) && p.src[p.pos] == ']' {
			p.pos++
			return arrID, true
		}
		for {
			elemID, elemOK := p.parseValue(depth + 1)
			if !elemOK {
				return -1, false
			}
			p.arena.AppendChild(arrID, elemID)
			p.skipWs()
			if p.pos >= len(p.src) {
				p.err = ErrUnexpectedEOF
				return -1, false
			}
			if p.src[p.pos] == ']' {
				p.pos++
				return arrID, true
			}
			if p.src[p.pos] != ',' {
				p.err = ErrInvalidSyntax
				return -1, false
			}
			p.pos++
		}

	case '{':
		p.pos++
		objID, ok := p.arena.AllocNode(KindObject)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		p.skipWs()
		if p.pos < len(p.src) && p.src[p.pos] == '}' {
			p.pos++
			return objID, true
		}
		for {
			p.skipWs()
			if p.pos >= len(p.src) || p.src[p.pos] != '"' {
				p.err = ErrInvalidSyntax
				return -1, false
			}
			kOff, kLen, kOK := p.parseStringIntoArena()
			if !kOK {
				return -1, false
			}
			p.skipWs()
			if p.pos >= len(p.src) || p.src[p.pos] != ':' {
				p.err = ErrInvalidSyntax
				return -1, false
			}
			p.pos++
			valID, valOK := p.parseValue(depth + 1)
			if !valOK {
				return -1, false
			}
			p.arena.Nodes[valID].KeyOff = kOff
			p.arena.Nodes[valID].KeyLen = kLen
			p.arena.AppendChild(objID, valID)

			p.skipWs()
			if p.pos >= len(p.src) {
				p.err = ErrUnexpectedEOF
				return -1, false
			}
			if p.src[p.pos] == '}' {
				p.pos++
				return objID, true
			}
			if p.src[p.pos] != ',' {
				p.err = ErrInvalidSyntax
				return -1, false
			}
			p.pos++
		}

	default:
		if b == '-' || (b >= '0' && b <= '9') {
			return p.parseNumber()
		}
		p.err = ErrInvalidSyntax
		return -1, false
	}
}

var gParser Parser

func ParseJSON(arena *DomArena, input string) (int32, ParseErr) {
	arena.Reset()
	gParser = Parser{
		src:   input,
		pos:   0,
		arena: arena,
		err:   ErrOK,
	}
	root, ok := gParser.parseValue(0)
	if !ok {
		return -1, gParser.err
	}
	gParser.skipWs()
	if gParser.pos != len(gParser.src) {
		return -1, ErrTrailingData
	}
	return root, ErrOK
}
