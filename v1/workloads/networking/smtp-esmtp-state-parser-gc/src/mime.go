package main

import (
	"bytes"
	"encoding/base64"
	"hash/crc32"
)

type EnvelopeResult struct {
	HeaderCount  int
	HasFrom      bool
	HasTo        bool
	HasSubject   bool
	HasMessageID bool
	IsMultipart  bool
	Boundary     [64]byte
	BoundaryLen  int
	IsBase64Body bool
	PartCount    int
	BodyBytes    int
	DecodedBytes int
	BodyCRC32    uint32
	DecodedCRC32 uint32
	HeadersHash  uint64
}

var (
	gCrcTable     crc32.Table
	gCrcTableInit bool
	gUnfolded     [2048]byte
	gB64Clean     [2048]byte
	gB64Out       [2048]byte
)

func ensureCrcTable() *crc32.Table {
	if !gCrcTableInit {
		for i := uint32(0); i < 256; i++ {
			c := i
			for k := 0; k < 8; k++ {
				if c&1 != 0 {
					c = crc32.IEEE ^ (c >> 1)
				} else {
					c >>= 1
				}
			}
			gCrcTable[i] = c
		}
		gCrcTableInit = true
	}
	return &gCrcTable
}

func fnv1aBytes(h uint64, data []byte) uint64 {
	for i := 0; i < len(data); i++ {
		h ^= uint64(data[i])
		h *= 1099511628211
	}
	return h
}

var (
	litBoundary = []byte("boundary=")
	litCRLF2    = []byte("\r\n\r\n")
	litLF2      = []byte("\n\n")
	litFrom     = []byte("From")
	litTo       = []byte("To")
	litSubject  = []byte("Subject")
	litMsgID    = []byte("Message-ID")
	litCType    = []byte("Content-Type")
	litCTE      = []byte("Content-Transfer-Encoding")
	litBase64   = []byte("base64")
	litDashDash = []byte("--")
)

func extractBoundary(val []byte, out *[64]byte) int {
	for i := 0; i+9 <= len(val); i++ {
		if eqFoldASCII(val[i:i+9], litBoundary) {
			rest := val[i+9:]
			if len(rest) > 0 && rest[0] == '"' {
				end := bytes.IndexByte(rest[1:], '"')
				if end > 0 && end <= len(out) {
					copy(out[:], rest[1:1+end])
					return end
				}
			} else {
				end := len(rest)
				for j := 0; j < len(rest); j++ {
					if rest[j] == ';' || rest[j] == ' ' || rest[j] == '\t' {
						end = j
						break
					}
				}
				if end > 0 && end <= len(out) {
					copy(out[:], rest[:end])
					return end
				}
			}
		}
	}
	return 0
}

func ParseMimeAndVerify(msg []byte, res *EnvelopeResult) {
	*res = EnvelopeResult{}
	res.HeadersHash = 14695981039346656037
	tbl := ensureCrcTable()

	hdrEnd := len(msg)
	bodyStart := len(msg)
	if idx := bytes.Index(msg, litCRLF2); idx >= 0 {
		hdrEnd = idx
		bodyStart = idx + 4
	} else if idx := bytes.Index(msg, litLF2); idx >= 0 {
		hdrEnd = idx
		bodyStart = idx + 2
	}

	uLen := 0
	hdrBytes := msg[:hdrEnd]
	pos := 0
	for pos < len(hdrBytes) {
		nl := bytes.IndexByte(hdrBytes[pos:], '\n')
		var line []byte
		if nl < 0 {
			line = hdrBytes[pos:]
			pos = len(hdrBytes)
		} else {
			line = hdrBytes[pos : pos+nl]
			pos += nl + 1
		}
		line = bytes.TrimRight(line, "\r")
		if len(line) == 0 {
			continue
		}
		isFolded := (line[0] == ' ' || line[0] == '\t')
		if isFolded && uLen > 0 {
			trimmed := bytes.TrimLeft(line, " \t")
			if uLen+1+len(trimmed) < len(gUnfolded) {
				gUnfolded[uLen] = ' '
				uLen++
				copy(gUnfolded[uLen:], trimmed)
				uLen += len(trimmed)
			}
		} else {
			if uLen > 0 && uLen < len(gUnfolded) {
				gUnfolded[uLen] = '\n'
				uLen++
			}
			if uLen+len(line) < len(gUnfolded) {
				copy(gUnfolded[uLen:], line)
				uLen += len(line)
			}
		}
	}

	uSlice := gUnfolded[:uLen]
	pos = 0
	for pos < len(uSlice) {
		nl := bytes.IndexByte(uSlice[pos:], '\n')
		var hline []byte
		if nl < 0 {
			hline = uSlice[pos:]
			pos = len(uSlice)
		} else {
			hline = uSlice[pos : pos+nl]
			pos += nl + 1
		}
		colon := bytes.IndexByte(hline, ':')
		if colon <= 0 {
			continue
		}
		name := bytes.TrimSpace(hline[:colon])
		val := bytes.TrimSpace(hline[colon+1:])
		res.HeaderCount++
		res.HeadersHash = fnv1aBytes(res.HeadersHash, name)
		res.HeadersHash = fnv1aBytes(res.HeadersHash, val)

		switch {
		case eqFoldASCII(name, litFrom):
			res.HasFrom = true
		case eqFoldASCII(name, litTo):
			res.HasTo = true
		case eqFoldASCII(name, litSubject):
			res.HasSubject = true
		case eqFoldASCII(name, litMsgID):
			res.HasMessageID = true
		case eqFoldASCII(name, litCType):
			if blen := extractBoundary(val, &res.Boundary); blen > 0 {
				res.IsMultipart = true
				res.BoundaryLen = blen
			}
		case eqFoldASCII(name, litCTE):
			if eqFoldASCII(val, litBase64) {
				res.IsBase64Body = true
			}
		}
	}

	body := msg[bodyStart:]
	res.BodyBytes = len(body)
	res.BodyCRC32 = crc32.Update(0, tbl, body)

	if res.IsMultipart && res.BoundaryLen > 0 {
		var marker [68]byte
		marker[0] = '-'
		marker[1] = '-'
		copy(marker[2:], res.Boundary[:res.BoundaryLen])
		mSlice := marker[:2+res.BoundaryLen]

		search := body
		for {
			idx := bytes.Index(search, mSlice)
			if idx < 0 {
				break
			}
			after := search[idx+len(mSlice):]
			if bytes.HasPrefix(after, litDashDash) {
				break
			}
			res.PartCount++
			nextIdx := bytes.Index(after, mSlice)
			if nextIdx > 0 {
				part := after[:nextIdx]
				if b64Idx := bytes.Index(part, litBase64); b64Idx >= 0 {
					if sep := bytes.Index(part, litCRLF2); sep >= 0 {
						dec, decCRC := decodeBase64Clean(part[sep+4:], tbl)
						res.DecodedBytes += dec
						res.DecodedCRC32 ^= decCRC
					}
				}
			}
			search = after
		}
	} else if res.IsBase64Body {
		res.DecodedBytes, res.DecodedCRC32 = decodeBase64Clean(body, tbl)
	}
}

func decodeBase64Clean(in []byte, tbl *crc32.Table) (int, uint32) {
	clen := 0
	for i := 0; i < len(in) && clen < len(gB64Clean); i++ {
		c := in[i]
		if c != '\r' && c != '\n' && c != ' ' && c != '\t' {
			gB64Clean[clen] = c
			clen++
		}
	}
	if clen == 0 {
		return 0, 0
	}
	n, err := base64.StdEncoding.Decode(gB64Out[:], gB64Clean[:clen])
	if err != nil {
		return 0, 0
	}
	return n, crc32.Update(0, tbl, gB64Out[:n])
}
