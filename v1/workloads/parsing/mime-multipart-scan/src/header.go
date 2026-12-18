package main

import "bytes"

const MaxParams = 16

type MimeParam struct {
	Name      [32]byte
	NameLen   int
	Value     [128]byte
	ValLen    int
	IsExt2231 bool
	SegIdx    int
}

type MimeHeaders struct {
	MediaType   [64]byte
	MediaLen    int
	Boundary    [128]byte
	BoundaryLen int
	Filename    [128]byte
	FilenameLen int
	Charset     [32]byte
	CharsetLen  int
	TransferEnc [32]byte
	TransferLen int
	ParamCount  int
	HeaderHash  uint64
}

func fnv64Bytes(h uint64, b []byte) uint64 {
	for _, c := range b {
		h ^= uint64(c)
		h *= 1099511628211
	}
	return h
}

func parseDecBytes(b []byte) (int, bool) {
	if len(b) == 0 {
		return 0, false
	}
	v := 0
	for _, c := range b {
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v*10 + int(c-'0')
	}
	return v, true
}
func toLowerByte(c byte) byte {
	if c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}

func trimASCII(b []byte) []byte {
	s := 0
	e := len(b)
	for s < e && (b[s] == ' ' || b[s] == '\t' || b[s] == '\r' || b[s] == '\n') {
		s++
	}
	for e > s && (b[e-1] == ' ' || b[e-1] == '\t' || b[e-1] == '\r' || b[e-1] == '\n') {
		e--
	}
	return b[s:e]
}

func eqFoldASCII(a []byte, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if toLowerByte(a[i]) != toLowerByte(b[i]) {
			return false
		}
	}
	return true
}

func copyLowerASCII(dst []byte, src []byte) int {
	n := len(src)
	if n > len(dst) {
		n = len(dst)
	}
	for i := 0; i < n; i++ {
		dst[i] = toLowerByte(src[i])
	}
	return n
}

func hexVal(c byte) (byte, bool) {
	if c >= '0' && c <= '9' {
		return c - '0', true
	}
	if c >= 'a' && c <= 'f' {
		return c - 'a' + 10, true
	}
	if c >= 'A' && c <= 'F' {
		return c - 'A' + 10, true
	}
	return 0, false
}

func decodePercent2231Into(dst []byte, src []byte) int {
	n := 0
	for i := 0; i < len(src) && n < len(dst); i++ {
		if src[i] == '%' && i+2 < len(src) {
			if hi, ok1 := hexVal(src[i+1]); ok1 {
				if lo, ok2 := hexVal(src[i+2]); ok2 {
					dst[n] = (hi << 4) | lo
					n++
					i += 2
					continue
				}
			}
		}
		dst[n] = src[i]
		n++
	}
	return n
}

var (
	gParams   [MaxParams]MimeParam
	gUnfolded [1024]byte
	gTmpVal   [256]byte
)

func parseParamList(raw []byte, params *[MaxParams]MimeParam) int {
	cnt := 0
	i := 0
	n := len(raw)
	for i < n && cnt < MaxParams {
		for i < n && (raw[i] == ';' || raw[i] == ' ' || raw[i] == '\t') {
			i++
		}
		if i >= n {
			break
		}
		eq := bytes.IndexByte(raw[i:], '=')
		if eq < 0 {
			break
		}
		keyBytes := trimASCII(raw[i : i+eq])
		i += eq + 1
		for i < n && (raw[i] == ' ' || raw[i] == '\t') {
			i++
		}
		vn := 0
		if i < n && raw[i] == '"' {
			i++
			for i < n && raw[i] != '"' {
				if raw[i] == '\\' && i+1 < n {
					i++
				}
				if vn < len(gTmpVal) {
					gTmpVal[vn] = raw[i]
					vn++
				}
				i++
			}
			if i < n && raw[i] == '"' {
				i++
			}
		} else {
			start := i
			for i < n && raw[i] != ';' {
				i++
			}
			trimmed := trimASCII(raw[start:i])
			vn = copy(gTmpVal[:], trimmed)
		}

		isExt := false
		segIdx := -1
		baseKey := keyBytes
		if star := bytes.IndexByte(keyBytes, '*'); star >= 0 {
			baseKey = keyBytes[:star]
			rest := keyBytes[star+1:]
			if len(rest) == 0 {
				isExt = true
			} else {
				if rest[len(rest)-1] == '*' {
					rest = rest[:len(rest)-1]
					isExt = true
				}
				if len(rest) > 0 {
					if idxVal, ok := parseDecBytes(rest); ok {
						segIdx = idxVal
					}
				}
			}
		}

		valSlice := gTmpVal[:vn]
		if isExt && segIdx <= 0 {
			if q1 := bytes.IndexByte(valSlice, '\''); q1 >= 0 {
				if q2 := bytes.IndexByte(valSlice[q1+1:], '\''); q2 >= 0 {
					valSlice = valSlice[q1+1+q2+1:]
				}
			}
		}

		p := &params[cnt]
		p.NameLen = copyLowerASCII(p.Name[:], baseKey)
		if isExt {
			p.ValLen = decodePercent2231Into(p.Value[:], valSlice)
		} else {
			p.ValLen = copy(p.Value[:], valSlice)
		}
		p.IsExt2231 = isExt
		p.SegIdx = segIdx
		cnt++
	}
	return cnt
}

func assembleRFC2231(params *[MaxParams]MimeParam, cnt int, target string, dst []byte) int {
	var segPtr [16]int
	for i := 0; i < 16; i++ {
		segPtr[i] = -1
	}
	maxSeg := -1
	plainIdx := -1
	for i := 0; i < cnt; i++ {
		if !eqFoldASCII(params[i].Name[:params[i].NameLen], target) {
			continue
		}
		if params[i].SegIdx >= 0 && params[i].SegIdx < 16 {
			segPtr[params[i].SegIdx] = i
			if params[i].SegIdx > maxSeg {
				maxSeg = params[i].SegIdx
			}
		} else if params[i].IsExt2231 {
			return copy(dst, params[i].Value[:params[i].ValLen])
		} else {
			plainIdx = i
		}
	}
	if maxSeg >= 0 {
		outLen := 0
		for s := 0; s <= maxSeg; s++ {
			idx := segPtr[s]
			if idx >= 0 {
				outLen += copy(dst[outLen:], params[idx].Value[:params[idx].ValLen])
			}
		}
		return outLen
	}
	if plainIdx >= 0 {
		return copy(dst, params[plainIdx].Value[:params[plainIdx].ValLen])
	}
	return 0
}

// ParseHeaders parses MIME headers from hdrBytes with folded-line unfolding.
func ParseHeaders(hdrBytes []byte, out *MimeHeaders) {
	out.MediaLen = copy(out.MediaType[:], "text/plain")
	out.BoundaryLen = 0
	out.FilenameLen = 0
	out.CharsetLen = 0
	out.TransferLen = 0
	out.ParamCount = 0
	out.HeaderHash = 14695981039346656037

	n := len(hdrBytes)
	i := 0
	for i < n {
		ulen := 0
		for i < n {
			eol := bytes.IndexByte(hdrBytes[i:], '\n')
			var seg []byte
			if eol < 0 {
				seg = hdrBytes[i:]
				i = n
			} else {
				seg = hdrBytes[i : i+eol]
				i += eol + 1
			}
			if len(seg) > 0 && seg[len(seg)-1] == '\r' {
				seg = seg[:len(seg)-1]
			}
			if ulen > 0 && ulen < len(gUnfolded) {
				gUnfolded[ulen] = ' '
				ulen++
			}
			ulen += copy(gUnfolded[ulen:], seg)
			if i < n && (hdrBytes[i] == ' ' || hdrBytes[i] == '\t') {
				for i < n && (hdrBytes[i] == ' ' || hdrBytes[i] == '\t') {
					i++
				}
				continue
			}
			break
		}

		line := gUnfolded[:ulen]
		colon := bytes.IndexByte(line, ':')
		if colon <= 0 {
			continue
		}
		name := trimASCII(line[:colon])
		val := trimASCII(line[colon+1:])
		out.HeaderHash = fnv64Bytes(out.HeaderHash, name)
		out.HeaderHash = fnv64Bytes(out.HeaderHash, val)

		if eqFoldASCII(name, "content-type") {
			semi := bytes.IndexByte(val, ';')
			if semi < 0 {
				out.MediaLen = copyLowerASCII(out.MediaType[:], trimASCII(val))
			} else {
				out.MediaLen = copyLowerASCII(out.MediaType[:], trimASCII(val[:semi]))
				pc := parseParamList(val[semi+1:], &gParams)
				out.ParamCount += pc
				if bl := assembleRFC2231(&gParams, pc, "boundary", out.Boundary[:]); bl > 0 {
					out.BoundaryLen = bl
				}
				if cl := assembleRFC2231(&gParams, pc, "charset", out.Charset[:]); cl > 0 {
					out.CharsetLen = copyLowerASCII(out.Charset[:], out.Charset[:cl])
				}
			}
		} else if eqFoldASCII(name, "content-disposition") {
			semi := bytes.IndexByte(val, ';')
			if semi >= 0 {
				pc := parseParamList(val[semi+1:], &gParams)
				out.ParamCount += pc
				if fl := assembleRFC2231(&gParams, pc, "filename", out.Filename[:]); fl > 0 {
					out.FilenameLen = fl
				}
			}
		} else if eqFoldASCII(name, "content-transfer-encoding") {
			out.TransferLen = copyLowerASCII(out.TransferEnc[:], val)
		}
	}
}
