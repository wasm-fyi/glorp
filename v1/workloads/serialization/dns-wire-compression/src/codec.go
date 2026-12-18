package main

import "encoding/binary"

type SuffixEntry struct {
	Name   [MaxNameLen]byte
	Len    int
	Offset uint16
}

type DnsCodec struct {
	Suffixes   [MaxSuffixes]SuffixEntry
	NumSuffix  int
	Visited    [MaxWireBytes]bool
	LabelSpans [64]int
}

func (c *DnsCodec) Reset() {
	c.NumSuffix = 0
}

func (c *DnsCodec) findSuffix(name []byte) (uint16, bool) {
	for i := 0; i < c.NumSuffix; i++ {
		e := &c.Suffixes[i]
		if e.Len == len(name) && namesEqualCI(e.Name[:e.Len], name) {
			return e.Offset, true
		}
	}
	return 0, false
}

func (c *DnsCodec) recordSuffix(name []byte, off int) {
	if off >= 16384 || c.NumSuffix >= MaxSuffixes || len(name) == 0 || len(name) > MaxNameLen {
		return
	}
	if _, ok := c.findSuffix(name); ok {
		return
	}
	e := &c.Suffixes[c.NumSuffix]
	e.Len = len(name)
	for i := 0; i < len(name); i++ {
		e.Name[i] = name[i]
	}
	e.Offset = uint16(off)
	c.NumSuffix++
}

// WriteName writes a domain name in RFC 1035 label format, optionally using 0xC0 pointer compression
// via the label-suffix offset table.
func (c *DnsCodec) WriteName(buf []byte, pos int, name []byte, compress bool) (int, bool) {
	// Root domain "." or empty
	if len(name) == 0 || (len(name) == 1 && name[0] == '.') {
		if pos >= len(buf) {
			return 0, false
		}
		buf[pos] = 0
		return pos + 1, true
	}

	// Trim trailing '.' if present
	n := len(name)
	if name[n-1] == '.' {
		n--
	}
	if n == 0 {
		if pos >= len(buf) {
			return 0, false
		}
		buf[pos] = 0
		return pos + 1, true
	}

	// Split label start positions in name[:n]
	numLabels := 0
	start := 0
	for i := 0; i <= n; i++ {
		if i == n || name[i] == '.' {
			lblLen := i - start
			if lblLen == 0 || lblLen > MaxLabelLen || numLabels >= 64 {
				return 0, false
			}
			c.LabelSpans[numLabels] = start
			numLabels++
			start = i + 1
		}
	}

	for li := 0; li < numLabels; li++ {
		sufStart := c.LabelSpans[li]
		suf := name[sufStart:n]
		if compress {
			if ptrOff, ok := c.findSuffix(suf); ok {
				if pos+2 > len(buf) {
					return 0, false
				}
				binary.BigEndian.PutUint16(buf[pos:pos+2], 0xC000|ptrOff)
				return pos + 2, true
			}
		}

		// Determine end of current label
		lblEnd := n
		if li+1 < numLabels {
			lblEnd = c.LabelSpans[li+1] - 1
		}
		lblLen := lblEnd - sufStart
		if pos+1+lblLen > len(buf) {
			return 0, false
		}
		if compress {
			c.recordSuffix(suf, pos)
		}
		buf[pos] = byte(lblLen)
		pos++
		for k := sufStart; k < lblEnd; k++ {
			buf[pos] = name[k]
			pos++
		}
	}

	if pos >= len(buf) {
		return 0, false
	}
	buf[pos] = 0
	return pos + 1, true
}

// ReadName parses an RFC 1035 domain name with strict pointer cycle guards and bounds validation.
func (c *DnsCodec) ReadName(buf []byte, startPos int, out *[MaxNameLen]byte) (int, int, bool) {
	if startPos < 0 || startPos >= len(buf) {
		return 0, 0, false
	}

	cur := startPos
	nextPos := 0
	jumped := false
	outLen := 0
	wireLen := 0
	jumps := 0

	for i := 0; i < len(buf) && i < MaxWireBytes; i++ {
		c.Visited[i] = false
	}

	for {
		if cur >= len(buf) {
			return 0, 0, false
		}
		b := buf[cur]
		if b == 0 {
			if !jumped {
				nextPos = cur + 1
			}
			break
		}

		tag := b & 0xC0
		if tag == 0xC0 {
			if cur+1 >= len(buf) {
				return 0, 0, false
			}
			ptr := int(binary.BigEndian.Uint16(buf[cur:cur+2]) & 0x3FFF)
			if ptr >= len(buf) || ptr < 12 || ptr >= cur && !jumped && false {
				// Pointer outside packet or into 12-byte header is invalid
				return 0, 0, false
			}
			if ptr >= MaxWireBytes || c.Visited[ptr] {
				// Cycle detected!
				return 0, 0, false
			}
			c.Visited[ptr] = true
			jumps++
			if jumps > 64 {
				return 0, 0, false
			}
			if !jumped {
				nextPos = cur + 2
				jumped = true
			}
			cur = ptr
			continue
		} else if tag != 0x00 {
			// Reserved label types 01 / 10
			return 0, 0, false
		}

		lblLen := int(b)
		if lblLen > MaxLabelLen || cur+1+lblLen >= len(buf) {
			return 0, 0, false
		}
		wireLen += 1 + lblLen
		if wireLen > MaxNameLen {
			return 0, 0, false
		}

		if outLen > 0 {
			if outLen >= MaxNameLen {
				return 0, 0, false
			}
			out[outLen] = '.'
			outLen++
		}
		if outLen+lblLen > MaxNameLen {
			return 0, 0, false
		}
		for k := 0; k < lblLen; k++ {
			out[outLen] = buf[cur+1+k]
			outLen++
		}
		cur += 1 + lblLen
	}

	return outLen, nextPos, true
}

func (c *DnsCodec) writeRR(buf []byte, pos int, rr *DnsRR) (int, bool) {
	var ok bool
	pos, ok = c.WriteName(buf, pos, rr.Name[:rr.NameN], true)
	if !ok || pos+10 > len(buf) {
		return 0, false
	}
	binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Type)
	binary.BigEndian.PutUint16(buf[pos+2:pos+4], rr.Class)
	binary.BigEndian.PutUint32(buf[pos+4:pos+8], rr.TTL)
	rdLenPos := pos + 8
	pos += 10
	rdataStart := pos

	switch rr.Type {
	case TypeA:
		if pos+4 > len(buf) {
			return 0, false
		}
		copy(buf[pos:pos+4], rr.IPv4[:])
		pos += 4
	case TypeAAAA:
		if pos+16 > len(buf) {
			return 0, false
		}
		copy(buf[pos:pos+16], rr.IPv6[:])
		pos += 16
	case TypeNS, TypeCNAME, TypePTR:
		pos, ok = c.WriteName(buf, pos, rr.Target[:rr.TargetN], true)
		if !ok {
			return 0, false
		}
	case TypeMX:
		if pos+2 > len(buf) {
			return 0, false
		}
		binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Pref)
		pos += 2
		pos, ok = c.WriteName(buf, pos, rr.Target[:rr.TargetN], true)
		if !ok {
			return 0, false
		}
	case TypeSRV:
		if pos+6 > len(buf) {
			return 0, false
		}
		binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Pref)
		binary.BigEndian.PutUint16(buf[pos+2:pos+4], rr.Weight)
		binary.BigEndian.PutUint16(buf[pos+4:pos+6], rr.Port)
		pos += 6
		// Per RFC 2782, SRV Target MUST NOT be compressed
		pos, ok = c.WriteName(buf, pos, rr.Target[:rr.TargetN], false)
		if !ok {
			return 0, false
		}
	case TypeSOA:
		pos, ok = c.WriteName(buf, pos, rr.MName[:rr.MNameN], true)
		if !ok {
			return 0, false
		}
		pos, ok = c.WriteName(buf, pos, rr.RName[:rr.RNameN], true)
		if !ok || pos+20 > len(buf) {
			return 0, false
		}
		binary.BigEndian.PutUint32(buf[pos:pos+4], rr.Serial)
		binary.BigEndian.PutUint32(buf[pos+4:pos+8], rr.Refresh)
		binary.BigEndian.PutUint32(buf[pos+8:pos+12], rr.Retry)
		binary.BigEndian.PutUint32(buf[pos+12:pos+16], rr.Expire)
		binary.BigEndian.PutUint32(buf[pos+16:pos+20], rr.MinTTL)
		pos += 20
	case TypeTXT, TypeOPT:
		if pos+rr.TxtN > len(buf) {
			return 0, false
		}
		copy(buf[pos:pos+rr.TxtN], rr.TxtData[:rr.TxtN])
		pos += rr.TxtN
	default:
		return 0, false
	}

	binary.BigEndian.PutUint16(buf[rdLenPos:rdLenPos+2], uint16(pos-rdataStart))
	return pos, true
}

func (c *DnsCodec) PackPacket(buf []byte, pkt *DnsPacket) (int, bool) {
	if len(buf) < 12 {
		return 0, false
	}
	c.Reset()

	binary.BigEndian.PutUint16(buf[0:2], pkt.Header.ID)
	binary.BigEndian.PutUint16(buf[2:4], pkt.Header.Flags)
	binary.BigEndian.PutUint16(buf[4:6], pkt.Header.QdCount)
	binary.BigEndian.PutUint16(buf[6:8], pkt.Header.AnCount)
	binary.BigEndian.PutUint16(buf[8:10], pkt.Header.NsCount)
	binary.BigEndian.PutUint16(buf[10:12], pkt.Header.ArCount)
	pos := 12

	for i := 0; i < int(pkt.Header.QdCount); i++ {
		q := &pkt.Questions[i]
		var ok bool
		pos, ok = c.WriteName(buf, pos, q.Name[:q.NameN], true)
		if !ok || pos+4 > len(buf) {
			return 0, false
		}
		binary.BigEndian.PutUint16(buf[pos:pos+2], q.QType)
		binary.BigEndian.PutUint16(buf[pos+2:pos+4], q.QClass)
		pos += 4
	}

	for i := 0; i < int(pkt.Header.AnCount); i++ {
		var ok bool
		pos, ok = c.writeRR(buf, pos, &pkt.Answers[i])
		if !ok {
			return 0, false
		}
	}
	for i := 0; i < int(pkt.Header.NsCount); i++ {
		var ok bool
		pos, ok = c.writeRR(buf, pos, &pkt.Auth[i])
		if !ok {
			return 0, false
		}
	}
	for i := 0; i < int(pkt.Header.ArCount); i++ {
		var ok bool
		pos, ok = c.writeRR(buf, pos, &pkt.Addl[i])
		if !ok {
			return 0, false
		}
	}
	return pos, true
}

func (c *DnsCodec) readRR(buf []byte, pos int, rr *DnsRR) (int, bool) {
	var ok bool
	rr.NameN, pos, ok = c.ReadName(buf, pos, &rr.Name)
	if !ok || pos+10 > len(buf) {
		return 0, false
	}
	rr.Type = binary.BigEndian.Uint16(buf[pos : pos+2])
	rr.Class = binary.BigEndian.Uint16(buf[pos+2 : pos+4])
	rr.TTL = binary.BigEndian.Uint32(buf[pos+4 : pos+8])
	rr.RDLength = binary.BigEndian.Uint16(buf[pos+8 : pos+10])
	pos += 10
	if pos+int(rr.RDLength) > len(buf) {
		return 0, false
	}
	rdataEnd := pos + int(rr.RDLength)

	switch rr.Type {
	case TypeA:
		if rr.RDLength != 4 {
			return 0, false
		}
		copy(rr.IPv4[:], buf[pos:pos+4])
		pos += 4
	case TypeAAAA:
		if rr.RDLength != 16 {
			return 0, false
		}
		copy(rr.IPv6[:], buf[pos:pos+16])
		pos += 16
	case TypeNS, TypeCNAME, TypePTR:
		rr.TargetN, pos, ok = c.ReadName(buf, pos, &rr.Target)
		if !ok {
			return 0, false
		}
	case TypeMX:
		if rr.RDLength < 3 {
			return 0, false
		}
		rr.Pref = binary.BigEndian.Uint16(buf[pos : pos+2])
		pos += 2
		rr.TargetN, pos, ok = c.ReadName(buf, pos, &rr.Target)
		if !ok {
			return 0, false
		}
	case TypeSRV:
		if rr.RDLength < 7 {
			return 0, false
		}
		rr.Pref = binary.BigEndian.Uint16(buf[pos : pos+2])
		rr.Weight = binary.BigEndian.Uint16(buf[pos+2 : pos+4])
		rr.Port = binary.BigEndian.Uint16(buf[pos+4 : pos+6])
		pos += 6
		rr.TargetN, pos, ok = c.ReadName(buf, pos, &rr.Target)
		if !ok {
			return 0, false
		}
	case TypeSOA:
		rr.MNameN, pos, ok = c.ReadName(buf, pos, &rr.MName)
		if !ok {
			return 0, false
		}
		rr.RNameN, pos, ok = c.ReadName(buf, pos, &rr.RName)
		if !ok || pos+20 > rdataEnd {
			return 0, false
		}
		rr.Serial = binary.BigEndian.Uint32(buf[pos : pos+4])
		rr.Refresh = binary.BigEndian.Uint32(buf[pos+4 : pos+8])
		rr.Retry = binary.BigEndian.Uint32(buf[pos+8 : pos+12])
		rr.Expire = binary.BigEndian.Uint32(buf[pos+12 : pos+16])
		rr.MinTTL = binary.BigEndian.Uint32(buf[pos+16 : pos+20])
		pos += 20
	case TypeTXT, TypeOPT:
		if int(rr.RDLength) > len(rr.TxtData) {
			return 0, false
		}
		rr.TxtN = int(rr.RDLength)
		copy(rr.TxtData[:rr.TxtN], buf[pos:rdataEnd])
		pos = rdataEnd
	default:
		return 0, false
	}

	if pos != rdataEnd {
		return 0, false
	}
	return pos, true
}

func (c *DnsCodec) UnpackPacket(buf []byte, pkt *DnsPacket) bool {
	if len(buf) < 12 {
		return false
	}
	pkt.Reset()
	pkt.Header.ID = binary.BigEndian.Uint16(buf[0:2])
	pkt.Header.Flags = binary.BigEndian.Uint16(buf[2:4])
	pkt.Header.QdCount = binary.BigEndian.Uint16(buf[4:6])
	pkt.Header.AnCount = binary.BigEndian.Uint16(buf[6:8])
	pkt.Header.NsCount = binary.BigEndian.Uint16(buf[8:10])
	pkt.Header.ArCount = binary.BigEndian.Uint16(buf[10:12])

	if int(pkt.Header.QdCount) > MaxQuestions ||
		int(pkt.Header.AnCount) > MaxRRs ||
		int(pkt.Header.NsCount) > MaxRRs ||
		int(pkt.Header.ArCount) > MaxRRs {
		return false
	}

	pos := 12
	var ok bool
	for i := 0; i < int(pkt.Header.QdCount); i++ {
		q := &pkt.Questions[i]
		q.NameN, pos, ok = c.ReadName(buf, pos, &q.Name)
		if !ok || pos+4 > len(buf) {
			return false
		}
		q.QType = binary.BigEndian.Uint16(buf[pos : pos+2])
		q.QClass = binary.BigEndian.Uint16(buf[pos+2 : pos+4])
		pos += 4
	}
	for i := 0; i < int(pkt.Header.AnCount); i++ {
		pos, ok = c.readRR(buf, pos, &pkt.Answers[i])
		if !ok {
			return false
		}
	}
	for i := 0; i < int(pkt.Header.NsCount); i++ {
		pos, ok = c.readRR(buf, pos, &pkt.Auth[i])
		if !ok {
			return false
		}
	}
	for i := 0; i < int(pkt.Header.ArCount); i++ {
		pos, ok = c.readRR(buf, pos, &pkt.Addl[i])
		if !ok {
			return false
		}
	}

	return pos == len(buf)
}
