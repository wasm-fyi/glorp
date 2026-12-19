package main

import (
	"bytes"
	"sort"
)

type KV struct {
	Key []byte
	Val []byte
}

type HTTPTransaction struct {
	Method       []byte
	Protocol     []byte
	URIRaw       []byte
	URI          []byte
	Filename     []byte
	RemoteAddr   []byte
	Headers      []KV
	Cookies      []KV
	Args         []KV
	Body         []byte
	RespStatus   int64
	RespHeaders  []KV
	RespBody     []byte
}

type TxAudit struct {
	InboundScore    int32
	OutboundScore   int32
	PLScores        [5]int32 // 1..4
	BlockedPhase    uint8
	TagMask         uint16
	MatchedRules    [32]int32
	MatchedCount    int
	TransformOps    uint32
	OperatorEvals   uint32
	OperatorHits    uint32
	MatchOffsetsSum uint64
}

type WAFEngine struct {
	Rules     CompiledRuleSet
	WS        TransformWorkspace
	RxScratch RegexScratch
	NumBuf    [32]byte
	HdrBuf    [512]byte
	Audit     TxAudit
}

func (e *WAFEngine) ResetAudit() {
	e.Audit = TxAudit{}
}

func formatIntAscii(dst []byte, v int64) []byte {
	if v == 0 {
		dst[0] = '0'
		return dst[:1]
	}
	neg := v < 0
	if neg {
		v = -v
	}
	var tmp [24]byte
	k := len(tmp)
	for v > 0 {
		k--
		tmp[k] = byte('0' + v%10)
		v /= 10
	}
	w := 0
	if neg {
		dst[w] = '-'
		w++
	}
	n := copy(dst[w:], tmp[k:])
	return dst[:w+n]
}

// evalOperator runs a compiled ModSecurity operator against a transformed byte slice.
// Returns (matched, diagnosticMetric).
func (e *WAFEngine) evalOperator(r *Rule, val []byte) (bool, uint32) {
	e.Audit.OperatorEvals++
	var matched bool
	var metric uint32

	switch r.OpKind {
	case OpRx:
		ok, endOff := e.Rules.Regexes[r.RegexIdx].Match(val, &e.RxScratch)
		matched = ok
		if ok {
			metric = uint32(endOff + 1)
		}
	case OpPm:
		ok, patIdx, off := e.Rules.ACs[r.ACIdx].Match(val)
		matched = ok
		if ok {
			metric = uint32((patIdx+1)*17 + off)
		}
	case OpDetectSQLi:
		matched, metric = detectSQLi(val)
	case OpDetectXSS:
		matched, metric = detectXSS(val)
	case OpContains:
		idx := bytes.Index(val, []byte(r.PatternStr))
		matched = idx >= 0
		if matched {
			metric = uint32(idx + 1)
		}
	case OpBeginsWith:
		matched = bytes.HasPrefix(val, []byte(r.PatternStr))
		if matched {
			metric = uint32(len(r.PatternStr))
		}
	case OpEndsWith:
		matched = bytes.HasSuffix(val, []byte(r.PatternStr))
		if matched {
			metric = uint32(len(val))
		}
	case OpStreq:
		matched = bytes.Equal(val, []byte(r.PatternStr))
		if matched {
			metric = uint32(len(val) + 1)
		}
	case OpGe:
		iv, ok := parseInt64Ascii(val)
		matched = ok && iv >= r.IntArg
		if matched {
			metric = uint32(iv)
		}
	case OpGt:
		iv, ok := parseInt64Ascii(val)
		matched = ok && iv > r.IntArg
		if matched {
			metric = uint32(iv)
		}
	case OpLt:
		iv, ok := parseInt64Ascii(val)
		matched = ok && iv < r.IntArg
		if matched {
			metric = uint32(iv)
		}
	case OpEq:
		iv, ok := parseInt64Ascii(val)
		matched = ok && iv == r.IntArg
		if matched {
			metric = uint32(iv)
		}
	case OpIpMatch:
		matched = matchCIDRs(val, e.Rules.CIDRs[r.CIDRIdx])
		if matched {
			metric = 1
		}
	case OpValidateByteRange:
		matched = validateByteRange(val, r.ByteLo, r.ByteHi)
		if matched {
			metric = uint32(len(val))
		}
	case OpValidateUtf8:
		matched = validateUtf8Invalid(val)
		if matched {
			metric = uint32(len(val))
		}
	}

	if r.Negated {
		matched = !matched
		if matched {
			metric ^= 0x55AA
		}
	}
	if matched {
		e.Audit.OperatorHits++
	}
	return matched, metric
}

func (e *WAFEngine) testOneValue(r *Rule, raw []byte) (bool, uint32) {
	transformed, changed := e.WS.ApplyChain(raw, r.Transforms)
	e.Audit.TransformOps += uint32(len(r.Transforms) + changed)
	return e.evalOperator(r, transformed)
}

func (e *WAFEngine) formatHeaderKV(kv KV) []byte {
	n := copy(e.HdrBuf[:], kv.Key)
	if n+2 < len(e.HdrBuf) {
		e.HdrBuf[n] = ':'
		e.HdrBuf[n+1] = ' '
		n += 2
	}
	n += copy(e.HdrBuf[n:], kv.Val)
	return e.HdrBuf[:n]
}

// evalRuleNode evaluates a single rule (not including chain children) against all its targets.
func (e *WAFEngine) evalRuleNode(r *Rule, tx *HTTPTransaction) (bool, uint32) {
	for _, tgt := range r.Targets {
		switch tgt {
		case VarRequestMethod:
			if ok, m := e.testOneValue(r, tx.Method); ok {
				return true, m
			}
		case VarRequestProtocol:
			if ok, m := e.testOneValue(r, tx.Protocol); ok {
				return true, m
			}
		case VarRequestURI:
			if ok, m := e.testOneValue(r, tx.URI); ok {
				return true, m
			}
		case VarRequestURIRaw:
			if ok, m := e.testOneValue(r, tx.URIRaw); ok {
				return true, m
			}
		case VarRequestFilename:
			if ok, m := e.testOneValue(r, tx.Filename); ok {
				return true, m
			}
		case VarRemoteAddr:
			if ok, m := e.testOneValue(r, tx.RemoteAddr); ok {
				return true, m
			}
		case VarRequestBody:
			if len(tx.Body) > 0 {
				if ok, m := e.testOneValue(r, tx.Body); ok {
					return true, m
				}
			}
		case VarArgs:
			for i := range tx.Args {
				if ok, m := e.testOneValue(r, tx.Args[i].Val); ok {
					return true, m
				}
			}
		case VarArgsNames:
			for i := range tx.Args {
				if ok, m := e.testOneValue(r, tx.Args[i].Key); ok {
					return true, m
				}
			}
		case VarRequestHeaders:
			for i := range tx.Headers {
				line := e.formatHeaderKV(tx.Headers[i])
				if ok, m := e.testOneValue(r, line); ok {
					return true, m
				}
			}
		case VarRequestHeadersNames:
			for i := range tx.Headers {
				if ok, m := e.testOneValue(r, tx.Headers[i].Key); ok {
					return true, m
				}
			}
		case VarRequestCookies:
			for i := range tx.Cookies {
				if ok, m := e.testOneValue(r, tx.Cookies[i].Val); ok {
					return true, m
				}
			}
		case VarResponseStatus:
			sb := formatIntAscii(e.NumBuf[:], tx.RespStatus)
			if ok, m := e.testOneValue(r, sb); ok {
				return true, m
			}
		case VarResponseHeaders:
			for i := range tx.RespHeaders {
				line := e.formatHeaderKV(tx.RespHeaders[i])
				if ok, m := e.testOneValue(r, line); ok {
					return true, m
				}
			}
		case VarResponseBody:
			if len(tx.RespBody) > 0 {
				if ok, m := e.testOneValue(r, tx.RespBody); ok {
					return true, m
				}
			}
		case VarTxInboundScore:
			sb := formatIntAscii(e.NumBuf[:], int64(e.Audit.InboundScore))
			if ok, m := e.testOneValue(r, sb); ok {
				return true, m
			}
		case VarTxOutboundScore:
			sb := formatIntAscii(e.NumBuf[:], int64(e.Audit.OutboundScore))
			if ok, m := e.testOneValue(r, sb); ok {
				return true, m
			}
		}
	}
	return false, 0
}

// evalRuleChain evaluates a rule and all its chained sub-rules (logical AND).
func (e *WAFEngine) evalRuleChain(r *Rule, tx *HTTPTransaction) (bool, uint32) {
	cur := r
	var totalMetric uint32
	for cur != nil {
		ok, m := e.evalRuleNode(cur, tx)
		if !ok {
			return false, 0
		}
		totalMetric = totalMetric*31 + m
		cur = cur.Chain
	}
	return true, totalMetric
}

// ProcessTransaction executes OWASP CRS Phases 1..4 for a single HTTP transaction
// at the requested Paranoia Level (1..4).
func (e *WAFEngine) ProcessTransaction(tx *HTTPTransaction, maxParanoia uint8) TxAudit {
	e.ResetAudit()

	for phase := uint8(1); phase <= 4; phase++ {
		rules := e.Rules.Phases[phase]
		skipUntil := int32(0)
		for i := range rules {
			r := &rules[i]
			if skipUntil != 0 {
				if r.ID == skipUntil {
					skipUntil = 0
				}
				continue
			}
			if r.ParanoiaLevel > maxParanoia {
				continue
			}
			matched, metric := e.evalRuleChain(r, tx)
			if !matched {
				continue
			}
			e.Audit.MatchOffsetsSum += uint64(metric) + uint64(r.ID)
			e.Audit.TagMask |= r.SetTag
			if e.Audit.MatchedCount < len(e.Audit.MatchedRules) {
				e.Audit.MatchedRules[e.Audit.MatchedCount] = r.ID
				e.Audit.MatchedCount++
			}
			if r.ScoreDelta != 0 {
				if phase <= 2 {
					e.Audit.InboundScore += int32(r.ScoreDelta)
				} else {
					e.Audit.OutboundScore += int32(r.ScoreDelta)
				}
				if r.ParanoiaLevel >= 1 && r.ParanoiaLevel <= 4 {
					e.Audit.PLScores[r.ParanoiaLevel] += int32(r.ScoreDelta)
				}
			}
			if r.SkipAfterRule != 0 {
				skipUntil = r.SkipAfterRule
			}
			if r.Action == ActDeny {
				e.Audit.BlockedPhase = phase
				// Inbound deny stops request processing (phases 1-2); outbound deny stops phase 4
				if phase <= 2 {
					break
				}
				break
			}
		}
		if e.Audit.BlockedPhase != 0 && phase <= 2 {
			// Skip backend response phases on blocked inbound requests
			break
		}
	}

	// Canonicalize matched rule list using stdlib sort.Slice
	if e.Audit.MatchedCount > 1 {
		matched := e.Audit.MatchedRules[:e.Audit.MatchedCount]
		sort.Slice(matched, func(i, j int) bool {
			return matched[i] < matched[j]
		})
	}
	return e.Audit
}
