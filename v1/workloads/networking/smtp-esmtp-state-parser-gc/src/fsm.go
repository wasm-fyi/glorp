package main

import (
	"bytes"
	"encoding/base64"
)

type SmtpState uint8

const (
	StateGreeting SmtpState = iota
	StateGreeted
	StateMailFrom
	StateRcptTo
	StateData
	StateAuthLoginUser
	StateAuthLoginPass
	StateQuit
)

const (
	MaxRecipients = 16
	MaxAddrLen    = 96
	MaxDataBytes  = 8192
	MaxReplyLog   = 64
)

type EsmtpExtensions struct {
	Pipelining bool
	SizeLimit  uint32
	EightBit   bool
	SmtpUtf8   bool
	Chunking   bool
	AuthPlain  bool
	AuthLogin  bool
}

type SmtpSession struct {
	State          SmtpState
	Ext            EsmtpExtensions
	ExtendedMode   bool
	Authenticated  bool
	AuthUser       [64]byte
	AuthUserLen    int
	ClientDomain   [64]byte
	ClientDomLen   int
	MailFrom       [MaxAddrLen]byte
	MailFromLen    int
	DeclaredSize   uint32
	Body8Bit       bool
	Recipients     [MaxRecipients][MaxAddrLen]byte
	RecipientLens  [MaxRecipients]int
	RecipientCount int
	DataBuf        [MaxDataBytes]byte
	DataLen        int
	ReplyCodes     [MaxReplyLog]uint16
	ReplyCount     int
	TxCount        uint32
	LastEnvelope   EnvelopeResult
	HasEnvelope    bool
}

func (s *SmtpSession) Reset(maxSize uint32) {
	s.State = StateGreeting
	s.Ext = EsmtpExtensions{
		Pipelining: true,
		SizeLimit:  maxSize,
		EightBit:   true,
		SmtpUtf8:   true,
		Chunking:   true,
		AuthPlain:  true,
		AuthLogin:  true,
	}
	s.ExtendedMode = false
	s.Authenticated = false
	s.AuthUserLen = 0
	s.ClientDomLen = 0
	s.ResetTransaction()
	s.ReplyCount = 0
	s.TxCount = 0
	s.HasEnvelope = false
}

func (s *SmtpSession) ResetTransaction() {
	s.MailFromLen = 0
	s.DeclaredSize = 0
	s.Body8Bit = false
	s.RecipientCount = 0
	s.DataLen = 0
	if s.State != StateGreeting && s.State != StateQuit {
		s.State = StateGreeted
	}
}

func (s *SmtpSession) pushReply(code uint16) uint16 {
	if s.ReplyCount < MaxReplyLog {
		s.ReplyCodes[s.ReplyCount] = code
		s.ReplyCount++
	}
	return code
}

func asciiUpper(b byte) byte {
	if b >= 'a' && b <= 'z' {
		return b - ('a' - 'A')
	}
	return b
}

func eqFoldASCII(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if asciiUpper(a[i]) != asciiUpper(b[i]) {
			return false
		}
	}
	return true
}

func hasPrefixFoldASCII(s, prefix []byte) bool {
	if len(s) < len(prefix) {
		return false
	}
	return eqFoldASCII(s[:len(prefix)], prefix)
}

func parseUintASCII(b []byte) (uint32, bool) {
	if len(b) == 0 {
		return 0, false
	}
	var v uint32
	for i := 0; i < len(b); i++ {
		c := b[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v*10 + uint32(c-'0')
	}
	return v, true
}

var (
	litPostmaster = []byte("postmaster")
	litEHLO       = []byte("EHLO")
	litHELO       = []byte("HELO")
	litAUTH       = []byte("AUTH")
	litPLAIN      = []byte("PLAIN")
	litLOGIN      = []byte("LOGIN")
	litMAIL       = []byte("MAIL")
	litFROM       = []byte("FROM:")
	litSIZE       = []byte("SIZE=")
	litBODY8      = []byte("BODY=8BITMIME")
	litBODY7      = []byte("BODY=7BIT")
	litSMTPUTF8   = []byte("SMTPUTF8")
	litRCPT       = []byte("RCPT")
	litTO         = []byte("TO:")
	litDATA       = []byte("DATA")
	litRSET       = []byte("RSET")
	litNOOP       = []byte("NOOP")
	litVRFY       = []byte("VRFY")
	litQUIT       = []byte("QUIT")
)

func parseAnglePath(arg []byte) (path []byte, rest []byte, ok bool) {
	trimmed := bytes.TrimLeft(arg, " \t")
	if len(trimmed) < 2 || trimmed[0] != '<' {
		return nil, nil, false
	}
	closeIdx := bytes.IndexByte(trimmed[1:], '>')
	if closeIdx < 0 {
		return nil, nil, false
	}
	path = trimmed[1 : 1+closeIdx]
	rest = bytes.TrimSpace(trimmed[2+closeIdx:])
	// Null reverse-path "<>" is valid for MAIL FROM, non-empty must have '@' for non-postmaster
	if len(path) > 0 {
		at := bytes.IndexByte(path, '@')
		if at <= 0 || at+1 >= len(path) {
			if !eqFoldASCII(path, litPostmaster) {
				return nil, nil, false
			}
		}
	}
	return path, rest, true
}

func (s *SmtpSession) Connect() uint16 {
	s.State = StateGreeted
	return s.pushReply(220)
}

func (s *SmtpSession) FeedLine(rawLine []byte) uint16 {
	// Strip trailing \r\n or \n
	line := bytes.TrimRight(rawLine, "\r\n")

	switch s.State {
	case StateQuit:
		return s.pushReply(503)

	case StateAuthLoginUser:
		var tmp [64]byte
		n, err := base64.StdEncoding.Decode(tmp[:], line)
		if err != nil || n == 0 {
			s.State = StateGreeted
			return s.pushReply(501)
		}
		copy(s.AuthUser[:], tmp[:n])
		s.AuthUserLen = n
		s.State = StateAuthLoginPass
		return s.pushReply(334)

	case StateAuthLoginPass:
		var tmp [64]byte
		n, err := base64.StdEncoding.Decode(tmp[:], line)
		s.State = StateGreeted
		if err != nil || n == 0 {
			return s.pushReply(535)
		}
		s.Authenticated = true
		return s.pushReply(235)

	case StateData:
		// RFC 5321 Section 4.5.2 dot-stuffing & termination
		if len(line) == 1 && line[0] == '.' {
			ParseMimeAndVerify(s.DataBuf[:s.DataLen], &s.LastEnvelope)
			s.HasEnvelope = true
			s.TxCount++
			s.ResetTransaction()
			return s.pushReply(250)
		}
		// Dot-unstuffing: if line begins with '.', remove first '.'
		content := line
		if len(content) > 0 && content[0] == '.' {
			content = content[1:]
		}
		if s.DataLen+len(content)+2 > MaxDataBytes {
			s.ResetTransaction()
			return s.pushReply(552)
		}
		copy(s.DataBuf[s.DataLen:], content)
		s.DataLen += len(content)
		s.DataBuf[s.DataLen] = '\r'
		s.DataBuf[s.DataLen+1] = '\n'
		s.DataLen += 2
		return 0 // Still accumulating DATA body
	}

	// Command parsing
	sp := bytes.IndexByte(line, ' ')
	var verb, arg []byte
	if sp < 0 {
		verb = line
	} else {
		verb = line[:sp]
		arg = bytes.TrimSpace(line[sp+1:])
	}

	switch {
	case eqFoldASCII(verb, litEHLO):
		if len(arg) == 0 || len(arg) > len(s.ClientDomain) {
			return s.pushReply(501)
		}
		copy(s.ClientDomain[:], arg)
		s.ClientDomLen = len(arg)
		s.ExtendedMode = true
		s.ResetTransaction()
		return s.pushReply(250)

	case eqFoldASCII(verb, litHELO):
		if len(arg) == 0 || len(arg) > len(s.ClientDomain) {
			return s.pushReply(501)
		}
		copy(s.ClientDomain[:], arg)
		s.ClientDomLen = len(arg)
		s.ExtendedMode = false
		s.ResetTransaction()
		return s.pushReply(250)

	case eqFoldASCII(verb, litAUTH):
		if s.ClientDomLen == 0 || s.State != StateGreeted {
			return s.pushReply(503)
		}
		if hasPrefixFoldASCII(arg, litPLAIN) {
			rest := bytes.TrimSpace(arg[5:])
			if len(rest) == 0 {
				return s.pushReply(501)
			}
			var decoded [96]byte
			n, err := base64.StdEncoding.Decode(decoded[:], rest)
			if err != nil {
				return s.pushReply(501)
			}
			// PLAIN format: [authzid]\0authcid\0passwd
			p1 := bytes.IndexByte(decoded[:n], 0)
			if p1 < 0 {
				return s.pushReply(535)
			}
			p2 := bytes.IndexByte(decoded[p1+1:n], 0)
			if p2 <= 0 || p1+1+p2+1 >= n {
				return s.pushReply(535)
			}
			user := decoded[p1+1 : p1+1+p2]
			copy(s.AuthUser[:], user)
			s.AuthUserLen = len(user)
			s.Authenticated = true
			return s.pushReply(235)
		} else if eqFoldASCII(arg, litLOGIN) {
			s.State = StateAuthLoginUser
			return s.pushReply(334)
		}
		return s.pushReply(504)

	case eqFoldASCII(verb, litMAIL):
		if s.ClientDomLen == 0 || (s.State != StateGreeted) {
			return s.pushReply(503)
		}
		if !hasPrefixFoldASCII(arg, litFROM) {
			return s.pushReply(501)
		}
		path, params, ok := parseAnglePath(arg[5:])
		if !ok || len(path) > MaxAddrLen {
			return s.pushReply(501)
		}
		// Parse ESMTP MAIL parameters (SIZE=, BODY=, SMTPUTF8)
		var declSize uint32
		body8Bit := false
		if len(params) > 0 {
			if !s.ExtendedMode {
				return s.pushReply(504)
			}
			p := params
			for len(p) > 0 {
				idx := bytes.IndexByte(p, ' ')
				var tok []byte
				if idx < 0 {
					tok = p
					p = nil
				} else {
					tok = p[:idx]
					p = bytes.TrimLeft(p[idx+1:], " ")
				}
				if hasPrefixFoldASCII(tok, litSIZE) {
					sz, szOk := parseUintASCII(tok[5:])
					if !szOk {
						return s.pushReply(501)
					}
					if sz > s.Ext.SizeLimit {
						return s.pushReply(552)
					}
					declSize = sz
				} else if eqFoldASCII(tok, litBODY8) {
					body8Bit = true
				} else if eqFoldASCII(tok, litBODY7) {
					body8Bit = false
				} else if eqFoldASCII(tok, litSMTPUTF8) {
					// accepted
				} else {
					return s.pushReply(555)
				}
			}
		}
		copy(s.MailFrom[:], path)
		s.MailFromLen = len(path)
		s.DeclaredSize = declSize
		s.Body8Bit = body8Bit
		s.RecipientCount = 0
		s.DataLen = 0
		s.State = StateMailFrom
		return s.pushReply(250)

	case eqFoldASCII(verb, litRCPT):
		if s.State != StateMailFrom && s.State != StateRcptTo {
			return s.pushReply(503)
		}
		if !hasPrefixFoldASCII(arg, litTO) {
			return s.pushReply(501)
		}
		path, _, ok := parseAnglePath(arg[3:])
		if !ok || len(path) == 0 || len(path) > MaxAddrLen {
			return s.pushReply(501)
		}
		if s.RecipientCount >= MaxRecipients {
			return s.pushReply(452)
		}
		copy(s.Recipients[s.RecipientCount][:], path)
		s.RecipientLens[s.RecipientCount] = len(path)
		s.RecipientCount++
		s.State = StateRcptTo
		return s.pushReply(250)

	case eqFoldASCII(verb, litDATA):
		if s.State != StateRcptTo || s.RecipientCount == 0 {
			return s.pushReply(503)
		}
		s.DataLen = 0
		s.State = StateData
		return s.pushReply(354)

	case eqFoldASCII(verb, litRSET):
		s.ResetTransaction()
		return s.pushReply(250)

	case eqFoldASCII(verb, litNOOP):
		return s.pushReply(250)

	case eqFoldASCII(verb, litVRFY):
		if len(arg) == 0 {
			return s.pushReply(501)
		}
		return s.pushReply(252)

	case eqFoldASCII(verb, litQUIT):
		s.State = StateQuit
		return s.pushReply(221)

	default:
		return s.pushReply(500)
	}
}

func (s *SmtpSession) FeedPipelinedBatch(stream []byte) int {
	lines := 0
	pos := 0
	for pos < len(stream) {
		nl := bytes.IndexByte(stream[pos:], '\n')
		var line []byte
		if nl < 0 {
			line = stream[pos:]
			pos = len(stream)
		} else {
			line = stream[pos : pos+nl+1]
			pos += nl + 1
		}
		s.FeedLine(line)
		lines++
	}
	return lines
}
