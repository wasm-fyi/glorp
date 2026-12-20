package main

var (
	gCodec   DnsCodec
	gPktIn   DnsPacket
	gPktOut  DnsPacket
	gWireBuf [MaxWireBytes]byte
	gNameOut [MaxNameLen]byte
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func verifyRfc1035Vectors() bool {
	// 1. RFC 1035 §4.1.4 pointer compression vector:
	// Header(12B), offset 20 = F.ISI.ARPA, offset 40 = FOO.F.ISI.ARPA (FOO -> ptr 20), offset 64 = ARPA (ptr 26)
	var rfc [96]byte
	// At offset 20: \x01F\x03ISI\x04ARPA\x00
	copy(rfc[20:], []byte{1, 'F', 3, 'I', 'S', 'I', 4, 'A', 'R', 'P', 'A', 0})
	// At offset 40: \x03FOO\xC0\x14 (ptr to offset 20)
	copy(rfc[40:], []byte{3, 'F', 'O', 'O', 0xC0, 20})
	// At offset 64: \xC0\x1A (ptr to offset 26 = "ARPA")
	copy(rfc[64:], []byte{0xC0, 26})

	n, next, ok := gCodec.ReadName(rfc[:], 40, &gNameOut)
	if !ok || next != 46 || !namesEqualCI(gNameOut[:n], []byte("FOO.F.ISI.ARPA")) {
		return false
	}
	n, next, ok = gCodec.ReadName(rfc[:], 64, &gNameOut)
	if !ok || next != 66 || !namesEqualCI(gNameOut[:n], []byte("ARPA")) {
		return false
	}

	// 2. Cycle guard: pointer loop at offset 12 -> 0xC0 0x0C MUST be rejected!
	var loopPkt [20]byte
	loopPkt[12] = 0xC0
	loopPkt[13] = 12
	if _, _, ok := gCodec.ReadName(loopPkt[:], 12, &gNameOut); ok {
		return false
	}

	// 3. Mutual 2-node pointer cycle (12 -> 14 -> 12) MUST be rejected!
	loopPkt[12] = 0xC0
	loopPkt[13] = 14
	loopPkt[14] = 0xC0
	loopPkt[15] = 12
	if _, _, ok := gCodec.ReadName(loopPkt[:], 12, &gNameOut); ok {
		return false
	}

	return true
}

func packetsEqual(a, b *DnsPacket) bool {
	if a.Header != b.Header {
		return false
	}
	for i := 0; i < int(a.Header.QdCount); i++ {
		qa := &a.Questions[i]
		qb := &b.Questions[i]
		if !namesEqualCI(qa.Name[:qa.NameN], qb.Name[:qb.NameN]) ||
			qa.QType != qb.QType || qa.QClass != qb.QClass {
			return false
		}
	}
	for i := 0; i < int(a.Header.AnCount); i++ {
		if !rrsEqual(&a.Answers[i], &b.Answers[i]) {
			return false
		}
	}
	for i := 0; i < int(a.Header.NsCount); i++ {
		if !rrsEqual(&a.Auth[i], &b.Auth[i]) {
			return false
		}
	}
	for i := 0; i < int(a.Header.ArCount); i++ {
		if !rrsEqual(&a.Addl[i], &b.Addl[i]) {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyRfc1035Vectors() {
		return 0xDEAD0001
	}

	var checksum uint64 = 14695981039346656037
	var rng uint64 = 0x444E535F31303335

	for round := 0; round < 32; round++ {
		buildZoneResponse(&gPktIn, round, &rng)

		wireLen, ok := gCodec.PackPacket(gWireBuf[:], &gPktIn)
		if !ok || wireLen < 12 {
			return 0xDEAD0002
		}

		// Verify 0xC0 pointer compression actually fired (compressed suffix count > 0)
		if gCodec.NumSuffix == 0 {
			return 0xDEAD0003
		}

		if !gCodec.UnpackPacket(gWireBuf[:wireLen], &gPktOut) {
			return 0xDEAD0004
		}
		if !packetsEqual(&gPktIn, &gPktOut) {
			return 0xDEAD0005
		}

		checksum = fnv1a64Bytes(checksum, gWireBuf[:wireLen])
		checksum ^= uint64(wireLen) | (uint64(gCodec.NumSuffix) << 16)
		checksum *= 1099511628211
	}

	return checksum
}

func main() {}
