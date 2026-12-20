package main

var gSrcBuf [32768]byte

func copyToSrc(s string) []byte {
	n := len(s)
	if n > len(gSrcBuf) {
		n = len(gSrcBuf)
	}
	for i := 0; i < n; i++ {
		gSrcBuf[i] = s[i]
	}
	return gSrcBuf[:n]
}

func fnvMixBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func fnvMixU64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= (v >> uint(i*8)) & 0xFF
		h *= 1099511628211
	}
	return h
}

func runZoneKAT() uint64 {
	gZone.Reset(copyToSrc(katZoneFile), ".")
	if !gZone.ParseZone() {
		return 0xDEAD0001
	}
	// Expected records: SOA, NS, NS, MX, A, AAAA, TXT, CNAME, SRV => 9
	if gZone.recCount != 9 {
		return 0xDEAD0002
	}
	soa := gZone.records[0]
	if soa.Type != TypeSOA || soa.TTL != 189000 || soa.Serial != 2026121801 || soa.Expire != 1209600 {
		return 0xDEAD0003
	}
	if !eqASCII(gZone.spanBytes(soa.Target2), "hostmaster.example.com.") {
		return 0xDEAD0004
	}
	// Inherited owner on NS #1 -> example.com., relative target ns1 -> ns1.example.com.
	ns1 := gZone.records[1]
	if !eqASCII(gZone.spanBytes(ns1.Owner), "example.com.") || !eqASCII(gZone.spanBytes(ns1.Target1), "ns1.example.com.") {
		return 0xDEAD0005
	}
	// TXT record (index 6): inherited owner www.example.com. & unescaped AB
	txt := gZone.records[6]
	if txt.Type != TypeTXT || !eqASCII(gZone.spanBytes(txt.Owner), "www.example.com.") {
		return 0xDEAD0006
	}
	if !eqASCII(gZone.spanBytes(txt.Target1), `v=spf1 "include:_spf" AB~all`) {
		return 0xDEAD0007
	}
	// SRV after $ORIGIN corp.example.com.
	srv := gZone.records[8]
	if srv.Type != TypeSRV || !eqASCII(gZone.spanBytes(srv.Owner), "_grpc._tcp.corp.example.com.") || srv.Port != 8443 {
		return 0xDEAD0008
	}
	return 0
}

func hashZoneRecords(h uint64) uint64 {
	h = fnvMixU64(h, uint64(gZone.recCount))
	for i := 0; i < gZone.recCount; i++ {
		r := gZone.records[i]
		h = fnvMixBytes(h, gZone.spanBytes(r.Owner))
		h = fnvMixU64(h, uint64(r.TTL))
		h = fnvMixU64(h, uint64(r.Class))
		h = fnvMixU64(h, uint64(r.Type))
		h = fnvMixBytes(h, gZone.spanBytes(r.Target1))
		h = fnvMixBytes(h, gZone.spanBytes(r.Target2))
		h = fnvMixU64(h, uint64(r.IPv4))
		h = fnvMixBytes(h, r.IPv6[:])
		h = fnvMixU64(h, uint64(r.Pref)|(uint64(r.Weight)<<16)|(uint64(r.Port)<<32))
		h = fnvMixU64(h, uint64(r.Serial)|(uint64(r.Minimum)<<32))
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if kat := runZoneKAT(); kat != 0 {
		return kat
	}

	var h uint64 = 14695981039346656037
	src := copyToSrc(corpZoneFile)
	for round := 0; round < 16; round++ {
		gZone.Reset(src, ".")
		if !gZone.ParseZone() {
			return 0xDEAD0010
		}
		h = hashZoneRecords(h)
	}
	return h
}

func main() {}
