package main

import "bytes"

const MaxParts = 64

type PartSummary struct {
	Depth       int
	MediaType   [64]byte
	MediaLen    int
	Filename    [128]byte
	FilenameLen int
	Charset     [32]byte
	CharsetLen  int
	BodyLen     int
	BodyHash    uint64
}

type ScanResult struct {
	Parts        [MaxParts]PartSummary
	PartCount    int
	BoundaryHits int
	CloseMarkers int
	NestedSplits int
	ScanErrors   int
	Digest       uint64
}

var (
	gScanRes     ScanResult
	gCurHdr      MimeHeaders
	gMatchers    [8]BMHMatcher
	sepCRLF2     = []byte{'\r', '\n', '\r', '\n'}
	sepLF2       = []byte{'\n', '\n'}
	prefMultpart = []byte{'m', 'u', 'l', 't', 'i', 'p', 'a', 'r', 't', '/'}
)

func splitHeadersBody(msg []byte) (hdr []byte, body []byte) {
	if idx := bytes.Index(msg, sepCRLF2); idx >= 0 {
		return msg[:idx], msg[idx+4:]
	}
	if idx := bytes.Index(msg, sepLF2); idx >= 0 {
		return msg[:idx], msg[idx+2:]
	}
	return nil, msg
}

func (sr *ScanResult) scanEntity(entity []byte, depth int) {
	if depth > 6 || sr.PartCount >= MaxParts {
		sr.ScanErrors++
		return
	}
	hdrBytes, body := splitHeadersBody(entity)
	ParseHeaders(hdrBytes, &gCurHdr)
	mt := gCurHdr.MediaType[:gCurHdr.MediaLen]
	sr.Digest = fnv64Bytes(sr.Digest, mt)
	sr.Digest ^= gCurHdr.HeaderHash

	if bytes.HasPrefix(mt, prefMultpart) && gCurHdr.BoundaryLen > 0 {
		sr.NestedSplits++
		matcher := &gMatchers[depth]
		if !matcher.Init(gCurHdr.Boundary[:gCurHdr.BoundaryLen]) {
			sr.ScanErrors++
			return
		}
		ls, after, isClose, found := matcher.NextBoundary(body, 0)
		if !found {
			sr.ScanErrors++
			return
		}
		_ = ls
		sr.BoundaryHits++
		if isClose {
			sr.CloseMarkers++
			return
		}

		cur := after
		for cur <= len(body) {
			nextLS, nextAfter, nextClose, ok := matcher.NextBoundary(body, cur)
			if !ok {
				if cur < len(body) {
					sr.scanEntity(body[cur:], depth+1)
				}
				sr.ScanErrors++
				break
			}
			sr.BoundaryHits++
			partSlice := body[cur:nextLS]
			sr.scanEntity(partSlice, depth+1)
			if nextClose {
				sr.CloseMarkers++
				break
			}
			cur = nextAfter
		}
		return
	}

	idx := sr.PartCount
	p := &sr.Parts[idx]
	p.Depth = depth
	p.MediaLen = copy(p.MediaType[:], mt)
	p.FilenameLen = copy(p.Filename[:], gCurHdr.Filename[:gCurHdr.FilenameLen])
	p.CharsetLen = copy(p.Charset[:], gCurHdr.Charset[:gCurHdr.CharsetLen])
	p.BodyLen = len(body)
	p.BodyHash = fnv64Bytes(14695981039346656037, body)
	sr.PartCount++

	sr.Digest = fnv64Bytes(sr.Digest, p.Filename[:p.FilenameLen])
	sr.Digest = fnv64Bytes(sr.Digest, p.Charset[:p.CharsetLen])
	sr.Digest ^= p.BodyHash + uint64(len(body))*1315423911
}

func ScanMimeMessage(raw []byte) *ScanResult {
	gScanRes.PartCount = 0
	gScanRes.BoundaryHits = 0
	gScanRes.CloseMarkers = 0
	gScanRes.NestedSplits = 0
	gScanRes.ScanErrors = 0
	gScanRes.Digest = 14695981039346656037
	gScanRes.scanEntity(raw, 0)
	return &gScanRes
}
