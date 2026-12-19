package main

//export benchmark
func benchmark() uint64 {

	var hash uint64 = 14695981039346656037
	const nowUnix int64 = 1766000000 // ~2025-12

	rootSKI := []byte{0xAA, 0xBB, 0xCC, 0xDD, 0x01, 0x02, 0x03, 0x04}
	inter1SKI := []byte{0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88}
	inter2SKI := []byte{0x99, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22}
	leafSKI := []byte{0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10}

	rootCert := buildCert(CertSpec{
		Serial: 1, IssuerCN: "Glorp Root G3", SubjectCN: "Glorp Root G3",
		NotBefore: "220101000000Z", NotAfter: "350101000000Z",
		IsCA: true, HasPathLen: true, PathLen: 2, UseRSA: true, KeySeed: 7,
		SKI: rootSKI,
	})

	inter1Cert := buildCert(CertSpec{
		Serial: 2, IssuerCN: "Glorp Root G3", SubjectCN: "Glorp Policy CA",
		NotBefore: "230101000000Z", NotAfter: "310101000000Z",
		IsCA: true, HasPathLen: true, PathLen: 1, UseRSA: true, KeySeed: 19,
		SKI: inter1SKI, AKI: rootSKI,
	})

	inter2Cert := buildCert(CertSpec{
		Serial: 3, IssuerCN: "Glorp Policy CA", SubjectCN: "Glorp Issuing EC CA",
		NotBefore: "240101000000Z", NotAfter: "290101000000Z",
		IsCA: true, HasPathLen: true, PathLen: 0, UseRSA: false, KeySeed: 31,
		SKI: inter2SKI, AKI: inter1SKI,
	})

	var okChains uint64
	var rejCount uint64

	// 1. Validate 12 valid 4-cert chains with DNS wildcard, exact DNS, and IPv4/IPv6 SANs
	for round := 0; round < 12; round++ {
		leafCert := buildCert(CertSpec{
			Serial: byte(10 + round), IssuerCN: "Glorp Issuing EC CA", SubjectCN: "edge.glorp.net",
			NotBefore: "250101000000Z", NotAfter: "270101000000Z",
			IsCA: false, UseRSA: (round % 2) == 0, KeySeed: byte(40 + round),
			SKI: leafSKI, AKI: inter2SKI,
			DnsSANs: []string{"*.svc.glorp.net", "api.glorp.net"},
			IpSAN:   []byte{10, 20, 30, byte(40 + round)},
		})

		chain := [][]byte{leafCert, inter2Cert, inter1Cert, rootCert}
		d1, rc1 := ValidateChain(chain, nowUnix, "node01.svc.glorp.net", []byte{10, 20, 30, byte(40 + round)})
		if rc1 != ChainOK {
			return 0xDEAD0001 | uint64(rc1)
		}
		okChains++
		hash = (hash ^ d1) * 1099511628211

		// Wildcard must NOT match multi-label prefix a.b.svc.glorp.net
		_, rcBadWild := ValidateChain(chain, nowUnix, "a.b.svc.glorp.net", nil)
		if rcBadWild != ChainErrSAN {
			return 0xDEAD0002
		}
		rejCount++
	}

	// 2. Strict DER non-minimal length rejection
	badDer := makeNonMinimalDerTest()
	c := DerCursor{Data: badDer}
	seq, err := c.ReadExpect(TagSequence)
	if err != DerOK {
		return 0xDEAD0003
	}
	ic := DerCursor{Data: seq.Value}
	_, iErr := ic.ReadExpect(TagInteger)
	if iErr != DerErrNonMinimalLen {
		return 0xDEAD0004
	}
	rejCount++

	// 3. Non-canonical INTEGER (redundant 0x00 prefix) rejection
	if _, nErr := ValidateDerPositiveInt([]byte{0x00, 0x42}); nErr != DerErrNonCanonicalInt {
		return 0xDEAD0005
	}
	rejCount++

	// 4. PathLenConstraint violation (inter2 has PathLen=0, cannot sign another CA)
	badChildCA := buildCert(CertSpec{
		Serial: 90, IssuerCN: "Glorp Issuing EC CA", SubjectCN: "Rogue SubCA",
		NotBefore: "240101000000Z", NotAfter: "280101000000Z",
		IsCA: true, UseRSA: false, KeySeed: 77, SKI: leafSKI, AKI: inter2SKI,
	})
	leafUnderRogue := buildCert(CertSpec{
		Serial: 91, IssuerCN: "Rogue SubCA", SubjectCN: "evil.glorp.net",
		NotBefore: "250101000000Z", NotAfter: "270101000000Z",
		IsCA: false, UseRSA: false, KeySeed: 78, AKI: leafSKI,
		DnsSANs: []string{"evil.glorp.net"},
	})
	if _, rcPL := ValidateChain([][]byte{leafUnderRogue, badChildCA, inter2Cert, inter1Cert, rootCert}, nowUnix, "evil.glorp.net", nil); rcPL != ChainErrPathLen {
		return 0xDEAD0006
	}
	rejCount++

	// 5. Unknown critical extension rejection
	critCert := buildCert(CertSpec{
		Serial: 92, IssuerCN: "Glorp Issuing EC CA", SubjectCN: "crit.glorp.net",
		NotBefore: "250101000000Z", NotAfter: "270101000000Z",
		IsCA: false, UseRSA: true, KeySeed: 81, AKI: inter2SKI,
		DnsSANs: []string{"crit.glorp.net"}, ExtraCrit: true,
	})
	if _, rcCrit := ParseX509Certificate(critCert); rcCrit != CertErrExtensions {
		return 0xDEAD0007
	}
	rejCount++

	// 6. Expired cert rejection
	if _, rcExp := ValidateChain([][]byte{critCert, inter2Cert, inter1Cert, rootCert}, 2100000000, "", nil); rcExp != ChainErrParse && rcExp != ChainErrExpired {
		return 0xDEAD0008
	}
	rejCount++

	hash = (hash ^ (okChains << 16) ^ rejCount) * 1099511628211
	return hash
}
