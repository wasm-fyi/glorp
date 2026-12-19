package main

import (
	"bytes"
	"strings"
)

type ParseState uint8

const (
	statePreamble ParseState = iota
	stateBoundaryTail
	stateHeaders
	stateBody
	stateDone
)

type PartSummary struct {
	Name        [48]byte
	NameLen     int
	Filename    [64]byte
	FilenameLen int
	ContentType [48]byte
	CTLen       int
	BodyBytes   uint64
	Digest      [32]byte
}

const MaxParts = 32

type MultipartParser struct {
	boundaryDash [80]byte // "--" + boundary
	dashLen      int
	crlfDash     [82]byte // "\r\n--" + boundary
	crlfDashLen  int

	firstMatcher BMHMatcher
	bodyMatcher  BMHMatcher

	state      ParseState
	ringBuf    [4096]byte
	bufLen     int
	headerBuf  [1024]byte
	headerLen  int
	sha        StreamSHA256
	curBodyLen uint64
	curName    [48]byte
	curNameLen int
	curFile    [64]byte
	curFileLen int
	curCT      [48]byte
	curCTLen   int

	Parts     [MaxParts]PartSummary
	PartCount int
	HadError  bool
}

func (p *MultipartParser) Reset(boundary string) bool {
	if len(boundary) == 0 || len(boundary) > 70 {
		return false
	}
	p.dashLen = 2 + len(boundary)
	p.boundaryDash[0] = '-'
	p.boundaryDash[1] = '-'
	copy(p.boundaryDash[2:], boundary)

	p.crlfDashLen = 2 + p.dashLen
	p.crlfDash[0] = '\r'
	p.crlfDash[1] = '\n'
	copy(p.crlfDash[2:], p.boundaryDash[:p.dashLen])

	if !p.firstMatcher.Init(p.boundaryDash[:p.dashLen]) {
		return false
	}
	if !p.bodyMatcher.Init(p.crlfDash[:p.crlfDashLen]) {
		return false
	}

	p.sha.Reset()
	p.state = statePreamble
	p.bufLen = 0
	p.headerLen = 0
	p.curBodyLen = 0
	p.curNameLen = 0
	p.curFileLen = 0
	p.curCTLen = 0
	p.PartCount = 0
	p.HadError = false
	return true
}

func (p *MultipartParser) Feed(chunk []byte) {
	pos := 0
	for pos < len(chunk) && p.state != stateDone && !p.HadError {
		space := len(p.ringBuf) - p.bufLen
		if space == 0 {
			p.HadError = true
			return
		}
		take := len(chunk) - pos
		if take > space {
			take = space
		}
		copy(p.ringBuf[p.bufLen:], chunk[pos:pos+take])
		p.bufLen += take
		pos += take
		p.processBuffer()
	}
}

func (p *MultipartParser) consumePrefix(n int) {
	if n >= p.bufLen {
		p.bufLen = 0
		return
	}
	copy(p.ringBuf[0:], p.ringBuf[n:p.bufLen])
	p.bufLen -= n
}

func (p *MultipartParser) processBuffer() {
	for p.state != stateDone && !p.HadError {
		switch p.state {
		case statePreamble:
			idx := p.firstMatcher.Search(p.ringBuf[:p.bufLen])
			if idx >= 0 {
				// Boundary at start or preceded by \n
				if idx == 0 || p.ringBuf[idx-1] == '\n' {
					p.consumePrefix(idx + p.dashLen)
					p.state = stateBoundaryTail
					continue
				}
				// False match inside preamble text; advance past it
				p.consumePrefix(idx + 1)
				continue
			}
			// Keep overlap of dashLen - 1 bytes
			if p.bufLen > p.dashLen {
				p.consumePrefix(p.bufLen - (p.dashLen - 1))
			}
			return

		case stateBoundaryTail:
			if p.bufLen < 2 {
				return
			}
			if p.ringBuf[0] == '-' && p.ringBuf[1] == '-' {
				p.state = stateDone
				p.bufLen = 0
				return
			}
			if p.ringBuf[0] == '\r' && p.ringBuf[1] == '\n' {
				p.consumePrefix(2)
				p.headerLen = 0
				p.curNameLen = 0
				p.curFileLen = 0
				p.curCTLen = 0
				p.curBodyLen = 0
				p.sha.Reset()
				p.state = stateHeaders
				continue
			}
			// Handle optional transport padding (OWS) before CRLF
			if p.ringBuf[0] == ' ' || p.ringBuf[0] == '\t' {
				p.consumePrefix(1)
				continue
			}
			p.HadError = true
			return

		case stateHeaders:
			// Scan for "\r\n\r\n" in accumulated header + ringBuf
			avail := len(p.headerBuf) - p.headerLen
			if avail == 0 {
				p.HadError = true
				return
			}
			take := p.bufLen
			if take > avail {
				take = avail
			}
			oldLen := p.headerLen
			copy(p.headerBuf[p.headerLen:], p.ringBuf[:take])
			p.headerLen += take

			idx := bytes.Index(p.headerBuf[:p.headerLen], []byte("\r\n\r\n"))
			if idx >= 0 {
				consumedFromRing := (idx + 4) - oldLen
				if consumedFromRing < 0 {
					consumedFromRing = 0
				}
				p.consumePrefix(consumedFromRing)
				p.parseHeaders(p.headerBuf[:idx])
				p.state = stateBody
				continue
			}
			p.consumePrefix(take)
			if p.bufLen == 0 {
				return
			}

		case stateBody:
			idx := p.bodyMatcher.Search(p.ringBuf[:p.bufLen])
			if idx >= 0 {
				if idx > 0 {
					p.sha.Write(p.ringBuf[:idx])
					p.curBodyLen += uint64(idx)
				}
				p.finalizePart()
				p.consumePrefix(idx + p.crlfDashLen)
				p.state = stateBoundaryTail
				continue
			}
			// Flush safe prefix while keeping overlap of crlfDashLen - 1 bytes
			if p.bufLen > p.crlfDashLen {
				safe := p.bufLen - (p.crlfDashLen - 1)
				p.sha.Write(p.ringBuf[:safe])
				p.curBodyLen += uint64(safe)
				p.consumePrefix(safe)
			}
			return
		}
	}
}

func (p *MultipartParser) finalizePart() {
	if p.PartCount >= MaxParts {
		return
	}
	sum := p.sha.Sum256()
	d := sum[:]
	ps := &p.Parts[p.PartCount]
	copy(ps.Name[:], p.curName[:p.curNameLen])
	ps.NameLen = p.curNameLen
	copy(ps.Filename[:], p.curFile[:p.curFileLen])
	ps.FilenameLen = p.curFileLen
	copy(ps.ContentType[:], p.curCT[:p.curCTLen])
	ps.CTLen = p.curCTLen
	ps.BodyBytes = p.curBodyLen
	copy(ps.Digest[:], d)
	p.PartCount++
}

func (p *MultipartParser) parseHeaders(raw []byte) {
	lines := bytes.Split(raw, []byte("\r\n"))
	for _, line := range lines {
		colon := bytes.IndexByte(line, ':')
		if colon <= 0 {
			continue
		}
		k := strings.TrimSpace(string(line[:colon]))
		v := strings.TrimSpace(string(line[colon+1:]))
		if strings.EqualFold(k, "Content-Disposition") {
			p.parseContentDisposition(v)
		} else if strings.EqualFold(k, "Content-Type") {
			n := len(v)
			if n > len(p.curCT) {
				n = len(p.curCT)
			}
			copy(p.curCT[:], v[:n])
			p.curCTLen = n
		}
	}
}

func unhex(c byte) (byte, bool) {
	switch {
	case c >= '0' && c <= '9':
		return c - '0', true
	case c >= 'a' && c <= 'f':
		return c - 'a' + 10, true
	case c >= 'A' && c <= 'F':
		return c - 'A' + 10, true
	default:
		return 0, false
	}
}

func decodeRFC5987(val string, dst []byte) int {
	// Format: charset'lang'percent-encoded
	first := strings.IndexByte(val, '\'')
	if first >= 0 {
		second := strings.IndexByte(val[first+1:], '\'')
		if second >= 0 {
			val = val[first+1+second+1:]
		}
	}
	out := 0
	for i := 0; i < len(val) && out < len(dst); i++ {
		if val[i] == '%' && i+2 < len(val) {
			hi, ok1 := unhex(val[i+1])
			lo, ok2 := unhex(val[i+2])
			if ok1 && ok2 {
				dst[out] = (hi << 4) | lo
				out++
				i += 2
				continue
			}
		}
		dst[out] = val[i]
		out++
	}
	return out
}

func (p *MultipartParser) parseContentDisposition(val string) {
	// Tokenize semicolon-separated parameters honoring quoted strings
	i := 0
	n := len(val)
	hasExtFilename := false

	for i < n {
		for i < n && (val[i] == ';' || val[i] == ' ' || val[i] == '\t') {
			i++
		}
		if i >= n {
			break
		}
		eq := -1
		semi := i
		inQuote := false
		for semi < n {
			c := val[semi]
			if c == '\\' && inQuote && semi+1 < n {
				semi += 2
				continue
			}
			if c == '"' {
				inQuote = !inQuote
			} else if c == ';' && !inQuote {
				break
			} else if c == '=' && !inQuote && eq < 0 {
				eq = semi
			}
			semi++
		}
		if eq > i {
			paramName := strings.TrimSpace(val[i:eq])
			rawVal := strings.TrimSpace(val[eq+1 : semi])
			var decoded [64]byte
			decLen := 0
			if len(rawVal) >= 2 && rawVal[0] == '"' && rawVal[len(rawVal)-1] == '"' {
				inner := rawVal[1 : len(rawVal)-1]
				for k := 0; k < len(inner) && decLen < len(decoded); k++ {
					if inner[k] == '\\' && k+1 < len(inner) {
						k++
					}
					decoded[decLen] = inner[k]
					decLen++
				}
			} else {
				for k := 0; k < len(rawVal) && decLen < len(decoded); k++ {
					decoded[decLen] = rawVal[k]
					decLen++
				}
			}

			if strings.EqualFold(paramName, "name") {
				cp := decLen
				if cp > len(p.curName) {
					cp = len(p.curName)
				}
				copy(p.curName[:], decoded[:cp])
				p.curNameLen = cp
			} else if strings.EqualFold(paramName, "filename*") {
				p.curFileLen = decodeRFC5987(string(decoded[:decLen]), p.curFile[:])
				hasExtFilename = true
			} else if strings.EqualFold(paramName, "filename") && !hasExtFilename {
				cp := decLen
				if cp > len(p.curFile) {
					cp = len(p.curFile)
				}
				copy(p.curFile[:], decoded[:cp])
				p.curFileLen = cp
			}
		}
		i = semi + 1
	}
}
