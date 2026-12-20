package main

type RRType uint16

const (
	TypeUnknown RRType = 0
	TypeA       RRType = 1
	TypeNS      RRType = 2
	TypeCNAME   RRType = 5
	TypeSOA     RRType = 6
	TypePTR     RRType = 12
	TypeMX      RRType = 15
	TypeTXT     RRType = 16
	TypeAAAA    RRType = 28
	TypeSRV     RRType = 33
	TypeCAA     RRType = 257
)

type RRClass uint16

const (
	ClassIN RRClass = 1
	ClassCH RRClass = 3
	ClassHS RRClass = 4
)

type Span struct {
	Off uint32
	Len uint32
}

type RRecord struct {
	Owner   Span
	TTL     uint32
	Class   RRClass
	Type    RRType
	// Type-specific fields
	Target1 Span // NS/CNAME/PTR/MX exchange/SRV target/SOA mname/TXT data
	Target2 Span // SOA rname / CAA tag+val
	IPv4    uint32
	IPv6    [16]byte
	Pref    uint16 // MX preference / SRV priority / CAA flags
	Weight  uint16 // SRV weight
	Port    uint16 // SRV port
	Serial  uint32 // SOA serial
	Refresh uint32 // SOA refresh
	Retry   uint32 // SOA retry
	Expire  uint32 // SOA expire
	Minimum uint32 // SOA minimum
}

const (
	MaxRecords   = 512
	DataPoolSize = 32768
)

type ZoneParser struct {
	lex           ZoneLexer
	origin        [256]byte
	originLen     int
	prevOwner     [256]byte
	prevOwnerLen  int
	defaultTTL    uint32
	hasDefaultTTL bool
	dataPool      [DataPoolSize]byte
	dataLen       uint32
	records       [MaxRecords]RRecord
	recCount      int
	tmpName       [512]byte
	tmpTXT        [2048]byte
}

var gZone ZoneParser

func (z *ZoneParser) Reset(src []byte, initialOrigin string) {
	z.lex.Reset(src)
	z.originLen = 0
	for i := 0; i < len(initialOrigin) && i < len(z.origin); i++ {
		z.origin[i] = toLowerASCII(initialOrigin[i])
		z.originLen++
	}
	z.prevOwnerLen = z.originLen
	for i := 0; i < z.originLen; i++ {
		z.prevOwner[i] = z.origin[i]
	}
	z.defaultTTL = 3600
	z.hasDefaultTTL = false
	z.dataLen = 0
	z.recCount = 0
}

func toLowerASCII(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func eqASCII(a []byte, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func eqFoldASCII(a []byte, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if toLowerASCII(a[i]) != toLowerASCII(b[i]) {
			return false
		}
	}
	return true
}

func (z *ZoneParser) intern(b []byte) Span {
	if z.dataLen+uint32(len(b)) > DataPoolSize {
		return Span{}
	}
	off := z.dataLen
	for i := 0; i < len(b); i++ {
		z.dataPool[off+uint32(i)] = b[i]
	}
	z.dataLen += uint32(len(b))
	return Span{Off: off, Len: uint32(len(b))}
}

func (z *ZoneParser) spanBytes(s Span) []byte {
	return z.dataPool[s.Off : s.Off+s.Len]
}

// expandName resolves `@`, relative labels, and FQDNs into canonical lowercase wire-validated domain name.
func (z *ZoneParser) expandName(raw []byte) (Span, bool) {
	if len(raw) == 0 {
		return Span{}, false
	}
	outLen := 0
	if len(raw) == 1 && raw[0] == '@' {
		for i := 0; i < z.originLen; i++ {
			z.tmpName[outLen] = z.origin[i]
			outLen++
		}
	} else if raw[len(raw)-1] == '.' {
		for i := 0; i < len(raw) && outLen < len(z.tmpName); i++ {
			z.tmpName[outLen] = toLowerASCII(raw[i])
			outLen++
		}
	} else {
		for i := 0; i < len(raw) && outLen < len(z.tmpName); i++ {
			z.tmpName[outLen] = toLowerASCII(raw[i])
			outLen++
		}
		if z.originLen > 0 && !(z.originLen == 1 && z.origin[0] == '.') {
			if outLen < len(z.tmpName) {
				z.tmpName[outLen] = '.'
				outLen++
			}
			for i := 0; i < z.originLen && outLen < len(z.tmpName); i++ {
				z.tmpName[outLen] = z.origin[i]
				outLen++
			}
		} else if outLen < len(z.tmpName) {
			z.tmpName[outLen] = '.'
			outLen++
		}
	}

	// Validate DNS label lengths (1..63) and total wire length (<= 255)
	if outLen == 0 || outLen > 253 {
		return Span{}, false
	}
	if !(outLen == 1 && z.tmpName[0] == '.') {
		lblLen := 0
		for i := 0; i < outLen; i++ {
			if z.tmpName[i] == '.' {
				if lblLen == 0 || lblLen > 63 {
					return Span{}, false
				}
				lblLen = 0
			} else {
				lblLen++
			}
		}
	}
	return z.intern(z.tmpName[:outLen]), true
}

// parseTTL parses numeric or BIND duration strings (`1w`, `2d`, `4h30m`, `3600`).
func parseTTL(b []byte) (uint32, bool) {
	if len(b) == 0 {
		return 0, false
	}
	var total uint64
	i := 0
	for i < len(b) {
		if b[i] < '0' || b[i] > '9' {
			return 0, false
		}
		var num uint64
		for i < len(b) && b[i] >= '0' && b[i] <= '9' {
			num = num*10 + uint64(b[i]-'0')
			i++
		}
		var mult uint64 = 1
		if i < len(b) {
			switch toLowerASCII(b[i]) {
			case 's':
				mult = 1
				i++
			case 'm':
				mult = 60
				i++
			case 'h':
				mult = 3600
				i++
			case 'd':
				mult = 86400
				i++
			case 'w':
				mult = 604800
				i++
			default:
				return 0, false
			}
		}
		total += num * mult
	}
	return uint32(total), true
}

func parseUint32(b []byte) (uint32, bool) {
	if len(b) == 0 {
		return 0, false
	}
	var v uint64
	for i := 0; i < len(b); i++ {
		if b[i] < '0' || b[i] > '9' {
			return 0, false
		}
		v = v*10 + uint64(b[i]-'0')
	}
	return uint32(v), true
}

func parseClass(b []byte) (RRClass, bool) {
	switch {
	case eqFoldASCII(b, "IN"):
		return ClassIN, true
	case eqFoldASCII(b, "CH"):
		return ClassCH, true
	case eqFoldASCII(b, "HS"):
		return ClassHS, true
	default:
		return 0, false
	}
}

func parseRRType(b []byte) RRType {
	switch {
	case eqFoldASCII(b, "A"):
		return TypeA
	case eqFoldASCII(b, "NS"):
		return TypeNS
	case eqFoldASCII(b, "CNAME"):
		return TypeCNAME
	case eqFoldASCII(b, "SOA"):
		return TypeSOA
	case eqFoldASCII(b, "PTR"):
		return TypePTR
	case eqFoldASCII(b, "MX"):
		return TypeMX
	case eqFoldASCII(b, "TXT"):
		return TypeTXT
	case eqFoldASCII(b, "AAAA"):
		return TypeAAAA
	case eqFoldASCII(b, "SRV"):
		return TypeSRV
	case eqFoldASCII(b, "CAA"):
		return TypeCAA
	default:
		return TypeUnknown
	}
}

func parseIPv4(b []byte) (uint32, bool) {
	var out uint32
	octet := 0
	pos := 0
	for octet < 4 {
		if pos >= len(b) || b[pos] < '0' || b[pos] > '9' {
			return 0, false
		}
		val := 0
		digits := 0
		for pos < len(b) && b[pos] >= '0' && b[pos] <= '9' {
			val = val*10 + int(b[pos]-'0')
			pos++
			digits++
		}
		if digits == 0 || val > 255 {
			return 0, false
		}
		out = (out << 8) | uint32(val)
		octet++
		if octet < 4 {
			if pos >= len(b) || b[pos] != '.' {
				return 0, false
			}
			pos++
		}
	}
	return out, pos == len(b)
}

func parseHexDigit(c byte) (uint16, bool) {
	switch {
	case c >= '0' && c <= '9':
		return uint16(c - '0'), true
	case c >= 'a' && c <= 'f':
		return uint16(c-'a') + 10, true
	case c >= 'A' && c <= 'F':
		return uint16(c-'A') + 10, true
	default:
		return 0, false
	}
}

func parseIPv6(b []byte) ([16]byte, bool) {
	var res [16]byte
	var groups [8]uint16
	gCount := 0
	compressAt := -1

	i := 0
	if len(b) >= 2 && b[0] == ':' && b[1] == ':' {
		compressAt = 0
		i = 2
	}
	for i < len(b) {
		if gCount >= 8 {
			return res, false
		}
		var val uint16
		digits := 0
		for i < len(b) && b[i] != ':' {
			d, ok := parseHexDigit(b[i])
			if !ok || digits >= 4 {
				return res, false
			}
			val = (val << 4) | d
			digits++
			i++
		}
		if digits == 0 {
			return res, false
		}
		groups[gCount] = val
		gCount++
		if i < len(b) {
			if b[i] != ':' {
				return res, false
			}
			i++
			if i < len(b) && b[i] == ':' {
				if compressAt != -1 {
					return res, false
				}
				compressAt = gCount
				i++
			}
		}
	}

	if compressAt != -1 {
		zeros := 8 - gCount
		if zeros < 1 {
			return res, false
		}
		for k := gCount - 1; k >= compressAt; k-- {
			groups[k+zeros] = groups[k]
		}
		for k := 0; k < zeros; k++ {
			groups[compressAt+k] = 0
		}
	} else if gCount != 8 {
		return res, false
	}

	for k := 0; k < 8; k++ {
		res[k*2] = byte(groups[k] >> 8)
		res[k*2+1] = byte(groups[k] & 0xFF)
	}
	return res, true
}

func (z *ZoneParser) ParseZone() bool {
	if !z.lex.Tokenize() {
		return false
	}

	idx := 0
	nToks := z.lex.tokCount
	for idx < nToks {
		t := z.lex.tokens[idx]
		if t.Kind == TokNewline {
			idx++
			continue
		}

		// Find end of logical line
		lineEnd := idx
		for lineEnd < nToks && z.lex.tokens[lineEnd].Kind != TokNewline {
			lineEnd++
		}

		firstBytes := z.lex.TokBytes(t)
		// Directives: $ORIGIN, $TTL
		if t.Kind == TokIdent && len(firstBytes) > 0 && firstBytes[0] == '$' {
			if eqFoldASCII(firstBytes, "$ORIGIN") {
				if idx+1 >= lineEnd {
					return false
				}
				exp, ok := z.expandName(z.lex.TokBytes(z.lex.tokens[idx+1]))
				if !ok {
					return false
				}
				eb := z.spanBytes(exp)
				z.originLen = len(eb)
				for k := 0; k < len(eb); k++ {
					z.origin[k] = eb[k]
				}
			} else if eqFoldASCII(firstBytes, "$TTL") {
				if idx+1 >= lineEnd {
					return false
				}
				ttl, ok := parseTTL(z.lex.TokBytes(z.lex.tokens[idx+1]))
				if !ok {
					return false
				}
				z.defaultTTL = ttl
				z.hasDefaultTTL = true
			}
			idx = lineEnd + 1
			continue
		}

		// Resource record line
		cur := idx
		var ownerSpan Span
		if t.Indented {
			ownerSpan = z.intern(z.prevOwner[:z.prevOwnerLen])
		} else {
			var ok bool
			ownerSpan, ok = z.expandName(firstBytes)
			if !ok {
				return false
			}
			ob := z.spanBytes(ownerSpan)
			z.prevOwnerLen = len(ob)
			for k := 0; k < len(ob); k++ {
				z.prevOwner[k] = ob[k]
			}
			cur++
		}

		ttl := z.defaultTTL
		cls := ClassIN
		seenTTL := false
		seenClass := false
		var rrType RRType

		for cur < lineEnd {
			tb := z.lex.TokBytes(z.lex.tokens[cur])
			if !seenTTL {
				if v, ok := parseTTL(tb); ok {
					ttl = v
					seenTTL = true
					cur++
					continue
				}
			}
			if !seenClass {
				if c, ok := parseClass(tb); ok {
					cls = c
					seenClass = true
					cur++
					continue
				}
			}
			rrType = parseRRType(tb)
			cur++
			break
		}

		if rrType == TypeUnknown {
			return false
		}
		if !seenTTL && !z.hasDefaultTTL && rrType != TypeSOA {
			ttl = z.defaultTTL
		}

		var rec RRecord
		rec.Owner = ownerSpan
		rec.TTL = ttl
		rec.Class = cls
		rec.Type = rrType

		switch rrType {
		case TypeA:
			if cur >= lineEnd {
				return false
			}
			ip4, ok := parseIPv4(z.lex.TokBytes(z.lex.tokens[cur]))
			if !ok {
				return false
			}
			rec.IPv4 = ip4

		case TypeAAAA:
			if cur >= lineEnd {
				return false
			}
			ip6, ok := parseIPv6(z.lex.TokBytes(z.lex.tokens[cur]))
			if !ok {
				return false
			}
			rec.IPv6 = ip6

		case TypeNS, TypeCNAME, TypePTR:
			if cur >= lineEnd {
				return false
			}
			tgt, ok := z.expandName(z.lex.TokBytes(z.lex.tokens[cur]))
			if !ok {
				return false
			}
			rec.Target1 = tgt

		case TypeMX:
			if cur+1 >= lineEnd {
				return false
			}
			pref, ok1 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur]))
			exch, ok2 := z.expandName(z.lex.TokBytes(z.lex.tokens[cur+1]))
			if !ok1 || !ok2 {
				return false
			}
			rec.Pref = uint16(pref)
			rec.Target1 = exch

		case TypeSOA:
			if cur+6 >= lineEnd {
				return false
			}
			mname, ok1 := z.expandName(z.lex.TokBytes(z.lex.tokens[cur]))
			rname, ok2 := z.expandName(z.lex.TokBytes(z.lex.tokens[cur+1]))
			ser, ok3 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur+2]))
			ref, ok4 := parseTTL(z.lex.TokBytes(z.lex.tokens[cur+3]))
			ret, ok5 := parseTTL(z.lex.TokBytes(z.lex.tokens[cur+4]))
			exp, ok6 := parseTTL(z.lex.TokBytes(z.lex.tokens[cur+5]))
			min, ok7 := parseTTL(z.lex.TokBytes(z.lex.tokens[cur+6]))
			if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7) {
				return false
			}
			rec.Target1 = mname
			rec.Target2 = rname
			rec.Serial = ser
			rec.Refresh = ref
			rec.Retry = ret
			rec.Expire = exp
			rec.Minimum = min
			if !z.hasDefaultTTL {
				z.defaultTTL = min
			}

		case TypeTXT:
			if cur >= lineEnd {
				return false
			}
			tLen := 0
			for cur < lineEnd {
				tb := z.lex.TokBytes(z.lex.tokens[cur])
				for k := 0; k < len(tb) && tLen < len(z.tmpTXT); k++ {
					z.tmpTXT[tLen] = tb[k]
					tLen++
				}
				cur++
			}
			rec.Target1 = z.intern(z.tmpTXT[:tLen])

		case TypeSRV:
			if cur+3 >= lineEnd {
				return false
			}
			pri, ok1 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur]))
			wgt, ok2 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur+1]))
			prt, ok3 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur+2]))
			tgt, ok4 := z.expandName(z.lex.TokBytes(z.lex.tokens[cur+3]))
			if !(ok1 && ok2 && ok3 && ok4) {
				return false
			}
			rec.Pref = uint16(pri)
			rec.Weight = uint16(wgt)
			rec.Port = uint16(prt)
			rec.Target1 = tgt

		case TypeCAA:
			if cur+2 >= lineEnd {
				return false
			}
			flg, ok1 := parseUint32(z.lex.TokBytes(z.lex.tokens[cur]))
			tag := z.lex.TokBytes(z.lex.tokens[cur+1])
			val := z.lex.TokBytes(z.lex.tokens[cur+2])
			if !ok1 {
				return false
			}
			rec.Pref = uint16(flg)
			rec.Target1 = z.intern(tag)
			rec.Target2 = z.intern(val)
		}

		if z.recCount < MaxRecords {
			z.records[z.recCount] = rec
			z.recCount++
		}
		idx = lineEnd + 1
	}

	return true
}
