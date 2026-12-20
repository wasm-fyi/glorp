package main

const katMultipartNested = "Content-Type: multipart/mixed;\r\n" +
	" boundary=\"----=_Outer_Bound_01\"\r\n" +
	"\r\n" +
	"This is a MIME preamble to ignore.\r\n" +
	"------=_Outer_Bound_01\r\n" +
	"Content-Type: multipart/alternative; boundary=alt_bound_99\r\n" +
	"\r\n" +
	"--alt_bound_99\r\n" +
	"Content-Type: text/plain; charset=\"utf-8\"\r\n" +
	"Content-Transfer-Encoding: 7bit\r\n" +
	"\r\n" +
	"Hello plain text body.\r\n" +
	"--alt_bound_99\r\n" +
	"Content-Type: text/html; charset=utf-8\r\n" +
	"\r\n" +
	"<p>Hello <b>HTML</b> body.</p>\r\n" +
	"--alt_bound_99--\r\n" +
	"------=_Outer_Bound_01\r\n" +
	"Content-Type: application/octet-stream;\r\n" +
	"\tname=\"report.bin\"\r\n" +
	"Content-Disposition: attachment;\r\n" +
	" filename*0*=utf-8''%72%65%70%6f;\r\n" +
	" filename*1*=%72%74%20%32%30%32%36%2e%62%69%6e\r\n" +
	"Content-Transfer-Encoding: base64\r\n" +
	"\r\n" +
	"QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo=\r\n" +
	"------=_Outer_Bound_01--\r\n" +
	"Epilogue ignored.\r\n"

const katFormData = "Content-Type: multipart/form-data; boundary=----WebKitForm777\r\n" +
	"\r\n" +
	"------WebKitForm777\r\n" +
	"Content-Disposition: form-data; name=\"user\"\r\n" +
	"\r\n" +
	"alice_wasm\r\n" +
	"------WebKitForm777\r\n" +
	"Content-Disposition: form-data; name=\"upload\"; filename=\"spec%20v1.txt\"\r\n" +
	"Content-Type: text/plain; charset=us-ascii\r\n" +
	"\r\n" +
	"payload--not-a-boundary\r\n--almost\r\nline3\r\n" +
	"------WebKitForm777--\r\n"

var gMimeBuf [8192]byte

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func appendBytes(pos int, s string) int {
	for i := 0; i < len(s) && pos < len(gMimeBuf); i++ {
		gMimeBuf[pos] = s[i]
		pos++
	}
	return pos
}

func appendDec(pos int, v int) int {
	var tmp [12]byte
	if v == 0 {
		if pos < len(gMimeBuf) {
			gMimeBuf[pos] = '0'
			pos++
		}
		return pos
	}
	t := 0
	for v > 0 {
		tmp[t] = byte('0' + (v % 10))
		v /= 10
		t++
	}
	for t > 0 && pos < len(gMimeBuf) {
		t--
		gMimeBuf[pos] = tmp[t]
		pos++
	}
	return pos
}

func buildSyntheticMime(seed int) []byte {
	pos := 0
	pos = appendBytes(pos, "Content-Type: multipart/mixed; boundary=b_root_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "\r\n\r\n--b_root_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "\r\nContent-Type: multipart/form-data; boundary=f_sub_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "\r\n\r\n")

	for i := 0; i < 6; i++ {
		pos = appendBytes(pos, "--f_sub_")
		pos = appendDec(pos, seed)
		pos = appendBytes(pos, "\r\nContent-Disposition: form-data; name=\"field_")
		pos = appendDec(pos, i)
		pos = appendBytes(pos, "\"; filename*=utf-8''part_")
		pos = appendDec(pos, seed*10+i)
		pos = appendBytes(pos, "%2Edat\r\nContent-Type: application/octet-stream\r\n\r\n")
		for k := 0; k < 24+i*7; k++ {
			b := byte('A' + ((seed*17 + i*13 + k*5) % 26))
			if pos < len(gMimeBuf) {
				gMimeBuf[pos] = b
				pos++
			}
		}
		pos = appendBytes(pos, "\r\n")
	}
	pos = appendBytes(pos, "--f_sub_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "--\r\n--b_root_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "\r\nContent-Type: text/plain; charset=utf-8\r\n\r\ntrailing note ")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "\r\n--b_root_")
	pos = appendDec(pos, seed)
	pos = appendBytes(pos, "--\r\n")
	return gMimeBuf[:pos]
}

func eqSliceStr(b []byte, s string) bool {
	if len(b) != len(s) {
		return false
	}
	for i := 0; i < len(b); i++ {
		if b[i] != s[i] {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	// KAT 1: Nested multipart/mixed + multipart/alternative + RFC 2231 filename*0* + filename*1*
	n1 := copy(gMimeBuf[:], katMultipartNested)
	r1 := ScanMimeMessage(gMimeBuf[:n1])
	if r1.ScanErrors != 0 || r1.PartCount != 3 || r1.NestedSplits != 2 || r1.CloseMarkers != 2 {
		return 0xDEAD0001
	}
	if !eqSliceStr(r1.Parts[2].Filename[:r1.Parts[2].FilenameLen], "report 2026.bin") {
		return 0xDEAD0002
	}
	digest = mix64(digest, r1.Digest)

	// KAT 2: multipart/form-data with false-positive boundary prefix inside payload
	n2 := copy(gMimeBuf[:], katFormData)
	r2 := ScanMimeMessage(gMimeBuf[:n2])
	if r2.ScanErrors != 0 || r2.PartCount != 2 || r2.Parts[1].BodyLen != 40 {
		return 0xDEAD0003
	}
	digest = mix64(digest, r2.Digest)

	for trial := 0; trial < 20; trial++ {
		msg := buildSyntheticMime(100 + trial)
		sr := ScanMimeMessage(msg)
		if sr.ScanErrors != 0 || sr.PartCount != 7 || sr.CloseMarkers != 2 {
			return 0xDEAD0100 + uint64(trial)
		}
		digest = mix64(digest, sr.Digest)
		digest = mix64(digest, (uint64(sr.PartCount)<<32)|(uint64(sr.BoundaryHits)<<16)|uint64(sr.NestedSplits))
	}

	return digest
}

func main() {}
