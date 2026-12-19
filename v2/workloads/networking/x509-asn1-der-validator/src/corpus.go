package main

func buildName(cn, org, country string) []byte {
	cAttr := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagOID, KnownOIDs[16].Raw),
		EncodeDerTLV(TagPrintable, []byte(country)),
	)
	oAttr := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagOID, KnownOIDs[15].Raw),
		EncodeDerTLV(TagUTF8String, []byte(org)),
	)
	cnAttr := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagOID, KnownOIDs[14].Raw),
		EncodeDerTLV(TagUTF8String, []byte(cn)),
	)
	return EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagSet, cAttr),
		EncodeDerTLV(TagSet, oAttr),
		EncodeDerTLV(TagSet, cnAttr),
	)
}

func buildAlgId(oid []byte, withNull bool) []byte {
	if withNull {
		return EncodeDerConcat(TagSequence, EncodeDerTLV(TagOID, oid), EncodeDerTLV(TagNull, nil))
	}
	return EncodeDerConcat(TagSequence, EncodeDerTLV(TagOID, oid))
}

func buildSpkiRsa(seed byte) []byte {
	// 128-byte (1024-bit) RSA modulus with MSB set and LSB odd
	mod := make([]byte, 129)
	mod[0] = 0x00 // positive sign guard for MSB=1
	mod[1] = 0xC1 | (seed & 0x1E)
	for i := 2; i < 128; i++ {
		mod[i] = byte((int(seed)*31 + i*17) & 0xFF)
	}
	mod[128] = 0x81 | (seed & 0x0E)
	exp := []byte{0x01, 0x00, 0x01} // 65537

	rsaSeq := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagInteger, mod),
		EncodeDerTLV(TagInteger, exp),
	)
	bs := make([]byte, 1+len(rsaSeq))
	bs[0] = 0x00
	copy(bs[1:], rsaSeq)

	return EncodeDerConcat(TagSequence,
		buildAlgId(KnownOIDs[3].Raw, true),
		EncodeDerTLV(TagBitString, bs),
	)
}

func buildSpkiEc(seed byte) []byte {
	alg := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagOID, KnownOIDs[4].Raw),
		EncodeDerTLV(TagOID, KnownOIDs[5].Raw),
	)
	pub := make([]byte, 66)
	pub[0] = 0x00 // unused bits
	pub[1] = 0x04 // uncompressed point
	for i := 2; i < 66; i++ {
		pub[i] = byte((int(seed)*19 + i*13) & 0xFF)
	}
	return EncodeDerConcat(TagSequence, alg, EncodeDerTLV(TagBitString, pub))
}

func buildExt(oid []byte, critical bool, inner []byte) []byte {
	if critical {
		return EncodeDerConcat(TagSequence,
			EncodeDerTLV(TagOID, oid),
			EncodeDerTLV(TagBoolean, []byte{0xFF}),
			EncodeDerTLV(TagOctetString, inner),
		)
	}
	return EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagOID, oid),
		EncodeDerTLV(TagOctetString, inner),
	)
}

type CertSpec struct {
	Serial     byte
	IssuerCN   string
	SubjectCN  string
	NotBefore  string
	NotAfter   string
	IsCA       bool
	HasPathLen bool
	PathLen    byte
	UseRSA     bool
	KeySeed    byte
	SKI        []byte
	AKI        []byte
	DnsSANs    []string
	IpSAN      []byte
	ExtraCrit  bool
}

func buildCert(spec CertSpec) []byte {
	ver := EncodeDerTLV(0xA0, EncodeDerTLV(TagInteger, []byte{0x02}))
	ser := EncodeDerTLV(TagInteger, []byte{0x12, 0x34, spec.Serial})
	sigAlg := buildAlgId(KnownOIDs[0].Raw, true)
	if !spec.UseRSA {
		sigAlg = buildAlgId(KnownOIDs[1].Raw, false)
	}
	issuer := buildName(spec.IssuerCN, "Glorp Trust", "US")
	subject := buildName(spec.SubjectCN, "Glorp Trust", "US")
	validity := EncodeDerConcat(TagSequence,
		EncodeDerTLV(TagUTCTime, []byte(spec.NotBefore)),
		EncodeDerTLV(TagUTCTime, []byte(spec.NotAfter)),
	)
	var spki []byte
	if spec.UseRSA {
		spki = buildSpkiRsa(spec.KeySeed)
	} else {
		spki = buildSpkiEc(spec.KeySeed)
	}

	var exts [][]byte
	// BasicConstraints
	if spec.IsCA {
		if spec.HasPathLen {
			bc := EncodeDerConcat(TagSequence,
				EncodeDerTLV(TagBoolean, []byte{0xFF}),
				EncodeDerTLV(TagInteger, []byte{spec.PathLen}),
			)
			exts = append(exts, buildExt(KnownOIDs[6].Raw, true, bc))
		} else {
			bc := EncodeDerConcat(TagSequence, EncodeDerTLV(TagBoolean, []byte{0xFF}))
			exts = append(exts, buildExt(KnownOIDs[6].Raw, true, bc))
		}
	} else {
		exts = append(exts, buildExt(KnownOIDs[6].Raw, true, EncodeDerTLV(TagSequence, nil)))
	}

	// KeyUsage
	if spec.IsCA {
		// digitalSignature | keyCertSign | cRLSign = 0x86 (unused 1 bit -> 0x01, 0x86)
		exts = append(exts, buildExt(KnownOIDs[7].Raw, true, EncodeDerTLV(TagBitString, []byte{0x01, 0x86})))
	} else {
		// digitalSignature | keyEncipherment = 0xA0 (unused 5 bits)
		exts = append(exts, buildExt(KnownOIDs[7].Raw, true, EncodeDerTLV(TagBitString, []byte{0x05, 0xA0})))
	}

	// SKI / AKI
	if len(spec.SKI) > 0 {
		exts = append(exts, buildExt(KnownOIDs[10].Raw, false, EncodeDerTLV(TagOctetString, spec.SKI)))
	}
	if len(spec.AKI) > 0 {
		akiSeq := EncodeDerTLV(TagSequence, EncodeDerTLV(0x80, spec.AKI))
		exts = append(exts, buildExt(KnownOIDs[11].Raw, false, akiSeq))
	}

	// SAN
	if len(spec.DnsSANs) > 0 || len(spec.IpSAN) > 0 {
		var sanParts [][]byte
		for _, d := range spec.DnsSANs {
			sanParts = append(sanParts, EncodeDerTLV(0x82, []byte(d)))
		}
		if len(spec.IpSAN) > 0 {
			sanParts = append(sanParts, EncodeDerTLV(0x87, spec.IpSAN))
		}
		exts = append(exts, buildExt(KnownOIDs[8].Raw, false, EncodeDerConcat(TagSequence, sanParts...)))
	}

	// EKU on leaf
	if !spec.IsCA {
		eku := EncodeDerConcat(TagSequence,
			EncodeDerTLV(TagOID, KnownOIDs[12].Raw),
			EncodeDerTLV(TagOID, KnownOIDs[13].Raw),
		)
		exts = append(exts, buildExt(KnownOIDs[9].Raw, false, eku))
	}

	if spec.ExtraCrit {
		exts = append(exts, buildExt([]byte{0x55, 0x1D, 0x7E}, true, EncodeDerTLV(TagOctetString, []byte{1, 2})))
	}

	extSeq := EncodeDerTLV(0xA3, EncodeDerConcat(TagSequence, exts...))
	tbs := EncodeDerConcat(TagSequence, ver, ser, sigAlg, issuer, validity, subject, spki, extSeq)
	sigBits := make([]byte, 65)
	sigBits[0] = 0x00
	for i := 1; i < 65; i++ {
		sigBits[i] = byte((int(spec.Serial)*11 + i*7) & 0xFF)
	}
	return EncodeDerConcat(TagSequence, tbs, sigAlg, EncodeDerTLV(TagBitString, sigBits))
}

func makeNonMinimalDerTest() []byte {
	// Valid cert mutated with non-minimal length 0x81 0x03 for a 3-byte integer
	c := buildCert(CertSpec{
		Serial: 1, IssuerCN: "Root CA", SubjectCN: "Root CA",
		NotBefore: "240101000000Z", NotAfter: "300101000000Z",
		IsCA: true, UseRSA: true, KeySeed: 1, SKI: []byte{1, 2, 3, 4},
	})
	// Find tag 0x02 0x03 0x12 0x34 0x01 and replace 0x03 with 0x81 0x03? No, construct invalid TLV directly:
	_ = c
	badInt := []byte{TagInteger, 0x81, 0x01, 0x05}
	return EncodeDerTLV(TagSequence, badInt)
}
