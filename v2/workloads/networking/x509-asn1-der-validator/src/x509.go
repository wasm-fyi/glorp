package main

import (
	"bytes"
	"crypto/sha256"
	"math/big"
)

type X509Cert struct {
	Version        int64
	Serial         *big.Int
	SigAlgTBS      OidKind
	SigAlgOuter    OidKind
	IssuerRaw      []byte
	SubjectRaw     []byte
	NotBefore      int64
	NotAfter       int64
	SpkiAlg        OidKind
	SpkiRaw        []byte
	TbsHash        [32]byte
	SpkiHash       [32]byte
	RsaModulusBits int
	Extensions     ExtensionsInfo
}

const (
	CertOK = iota
	CertErrDER
	CertErrVersion
	CertErrSigAlgMismatch
	CertErrTimeFormat
	CertErrSPKI
	CertErrExtensions
)

func parseTwoDigits(b []byte) (int64, bool) {
	if len(b) < 2 || b[0] < '0' || b[0] > '9' || b[1] < '0' || b[1] > '9' {
		return 0, false
	}
	return int64(b[0]-'0')*10 + int64(b[1]-'0'), true
}

func daysSinceEpoch(year, month, day int64) int64 {
	// Howard Hinnant civil-from-days / days-from-civil formula
	y := year
	if month <= 2 {
		y--
	}
	var era int64
	if y >= 0 {
		era = y / 400
	} else {
		era = (y - 399) / 400
	}
	yoe := y - era*400
	var mAdj int64
	if month > 2 {
		mAdj = month - 3
	} else {
		mAdj = month + 9
	}
	doy := (153*mAdj+2)/5 + day - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return era*146097 + doe - 719468
}

func parseAsn1Time(tlv DerTLV) (int64, bool) {
	b := tlv.Value
	var year, mon, day, hour, min, sec int64
	var ok bool
	off := 0
	if tlv.Tag == TagUTCTime {
		if len(b) != 13 || b[12] != 'Z' {
			return 0, false
		}
		var yy int64
		yy, ok = parseTwoDigits(b[0:2])
		if !ok {
			return 0, false
		}
		if yy >= 50 {
			year = 1900 + yy
		} else {
			year = 2000 + yy
		}
		off = 2
	} else if tlv.Tag == TagGenTime {
		if len(b) != 15 || b[14] != 'Z' {
			return 0, false
		}
		yHi, ok1 := parseTwoDigits(b[0:2])
		yLo, ok2 := parseTwoDigits(b[2:4])
		if !ok1 || !ok2 {
			return 0, false
		}
		year = yHi*100 + yLo
		off = 4
	} else {
		return 0, false
	}

	if mon, ok = parseTwoDigits(b[off : off+2]); !ok || mon < 1 || mon > 12 {
		return 0, false
	}
	if day, ok = parseTwoDigits(b[off+2 : off+4]); !ok || day < 1 || day > 31 {
		return 0, false
	}
	if hour, ok = parseTwoDigits(b[off+4 : off+6]); !ok || hour > 23 {
		return 0, false
	}
	if min, ok = parseTwoDigits(b[off+6 : off+8]); !ok || min > 59 {
		return 0, false
	}
	if sec, ok = parseTwoDigits(b[off+8 : off+10]); !ok || sec > 59 {
		return 0, false
	}
	days := daysSinceEpoch(year, mon, day)
	return days*86400 + hour*3600 + min*60 + sec, true
}

func parseAlgId(raw []byte, stack *DerCursorStack) (OidKind, int) {
	if stack.Push(raw) != DerOK {
		return OidUnknown, DerErrStackDepth
	}
	c := stack.Top()
	ot, err := c.ReadExpect(TagOID)
	if err != DerOK || ValidateDerOID(ot.Value) != DerOK {
		return OidUnknown, DerErrInvalidOID
	}
	kind := LookupOID(ot.Value)
	if c.Remaining() > 0 {
		// Optional parameters (NULL or curve OID)
		pt, pErr := c.ReadTLV()
		if pErr != DerOK {
			return OidUnknown, pErr
		}
		if pt.Tag == TagOID && ValidateDerOID(pt.Value) != DerOK {
			return OidUnknown, DerErrInvalidOID
		}
	}
	if popErr := stack.Pop(); popErr != DerOK {
		return OidUnknown, popErr
	}
	return kind, DerOK
}

func ParseX509Certificate(derBytes []byte) (X509Cert, int) {
	var cert X509Cert
	var stack DerCursorStack

	top := DerCursor{Data: derBytes}
	certSeq, err := top.ReadExpect(TagSequence)
	if err != DerOK || top.Remaining() != 0 {
		return cert, CertErrDER
	}
	if stack.Push(certSeq.Value) != DerOK {
		return cert, CertErrDER
	}
	cc := stack.Top()

	// 1. TBSCertificate
	tbsTLV, err := cc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	cert.TbsHash = sha256.Sum256(tbsTLV.Raw)

	// 2. Outer signatureAlgorithm
	outerAlgTLV, err := cc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	outerAlg, aErr := parseAlgId(outerAlgTLV.Value, &stack)
	if aErr != DerOK || outerAlg == OidUnknown {
		return cert, CertErrDER
	}
	cert.SigAlgOuter = outerAlg

	// 3. Outer signatureValue
	sigTLV, err := cc.ReadExpect(TagBitString)
	if err != DerOK {
		return cert, CertErrDER
	}
	if _, _, bErr := ValidateDerBitString(sigTLV.Value); bErr != DerOK {
		return cert, CertErrDER
	}
	if stack.Pop() != DerOK {
		return cert, CertErrDER
	}

	// Parse inside TBSCertificate
	if stack.Push(tbsTLV.Value) != DerOK {
		return cert, CertErrDER
	}
	tc := stack.Top()

	// Version [0] EXPLICIT INTEGER DEFAULT v1(0)
	cert.Version = 0
	if tag, ok := tc.PeekTag(); ok && tag == 0xA0 {
		verWrap, vErr := tc.ReadExpect(0xA0)
		if vErr != DerOK {
			return cert, CertErrDER
		}
		if stack.Push(verWrap.Value) != DerOK {
			return cert, CertErrDER
		}
		verInt, viErr := stack.Top().ReadExpect(TagInteger)
		if viErr != DerOK {
			return cert, CertErrDER
		}
		v, sErr := ValidateDerSmallInt(verInt.Value)
		if sErr != DerOK || v != 2 || stack.Pop() != DerOK {
			return cert, CertErrVersion
		}
		cert.Version = v
	}

	// SerialNumber
	serTLV, err := tc.ReadExpect(TagInteger)
	if err != DerOK {
		return cert, CertErrDER
	}
	ser, sErr := ValidateDerPositiveInt(serTLV.Value)
	if sErr != DerOK {
		return cert, CertErrDER
	}
	cert.Serial = ser

	// TBS signature AlgorithmIdentifier must match outer signatureAlgorithm
	tbsAlgTLV, err := tc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	tbsAlg, aErr := parseAlgId(tbsAlgTLV.Value, &stack)
	if aErr != DerOK {
		return cert, CertErrDER
	}
	cert.SigAlgTBS = tbsAlg
	if !bytes.Equal(tbsAlgTLV.Raw, outerAlgTLV.Raw) || tbsAlg != outerAlg {
		return cert, CertErrSigAlgMismatch
	}

	// Issuer & Validity & Subject
	issuerTLV, err := tc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	cert.IssuerRaw = issuerTLV.Raw

	valTLV, err := tc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	if stack.Push(valTLV.Value) != DerOK {
		return cert, CertErrDER
	}
	nbTLV, err1 := stack.Top().ReadTLV()
	naTLV, err2 := stack.Top().ReadTLV()
	if err1 != DerOK || err2 != DerOK || stack.Pop() != DerOK {
		return cert, CertErrTimeFormat
	}
	nb, ok1 := parseAsn1Time(nbTLV)
	na, ok2 := parseAsn1Time(naTLV)
	if !ok1 || !ok2 || nb >= na {
		return cert, CertErrTimeFormat
	}
	cert.NotBefore = nb
	cert.NotAfter = na

	subjTLV, err := tc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrDER
	}
	cert.SubjectRaw = subjTLV.Raw

	// SubjectPublicKeyInfo
	spkiTLV, err := tc.ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrSPKI
	}
	cert.SpkiRaw = spkiTLV.Raw
	cert.SpkiHash = sha256.Sum256(spkiTLV.Raw)
	if stack.Push(spkiTLV.Value) != DerOK {
		return cert, CertErrSPKI
	}
	spkiAlgTLV, err := stack.Top().ReadExpect(TagSequence)
	if err != DerOK {
		return cert, CertErrSPKI
	}
	spkiAlg, aErr := parseAlgId(spkiAlgTLV.Value, &stack)
	if aErr != DerOK || spkiAlg == OidUnknown {
		return cert, CertErrSPKI
	}
	cert.SpkiAlg = spkiAlg
	spkiBitsTLV, err := stack.Top().ReadExpect(TagBitString)
	if err != DerOK {
		return cert, CertErrSPKI
	}
	keyBytes, _, bErr := ValidateDerBitString(spkiBitsTLV.Value)
	if bErr != DerOK || len(keyBytes) < 32 || stack.Pop() != DerOK {
		return cert, CertErrSPKI
	}
	if spkiAlg == OidRsaEncryption {
		// Parse RSAPublicKey SEQUENCE { modulus INTEGER, publicExponent INTEGER }
		rc := DerCursor{Data: keyBytes}
		rseq, rErr := rc.ReadExpect(TagSequence)
		if rErr != DerOK || rc.Remaining() != 0 {
			return cert, CertErrSPKI
		}
		if stack.Push(rseq.Value) != DerOK {
			return cert, CertErrSPKI
		}
		modTLV, mErr := stack.Top().ReadExpect(TagInteger)
		expTLV, eErr := stack.Top().ReadExpect(TagInteger)
		if mErr != DerOK || eErr != DerOK || stack.Pop() != DerOK {
			return cert, CertErrSPKI
		}
		modInt, miErr := ValidateDerPositiveInt(modTLV.Value)
		expInt, eiErr := ValidateDerPositiveInt(expTLV.Value)
		if miErr != DerOK || eiErr != DerOK || expInt.Sign() <= 0 || modInt.BitLen() < 1024 {
			return cert, CertErrSPKI
		}
		cert.RsaModulusBits = modInt.BitLen()
	}

	// Extensions [3] EXPLICIT SEQUENCE OF Extension (required for v3)
	if tag, ok := tc.PeekTag(); ok && tag == 0xA3 {
		if cert.Version < 2 {
			return cert, CertErrExtensions
		}
		extWrap, eErr := tc.ReadExpect(0xA3)
		if eErr != DerOK {
			return cert, CertErrDER
		}
		if stack.Push(extWrap.Value) != DerOK {
			return cert, CertErrDER
		}
		extSeq, sErr := stack.Top().ReadExpect(TagSequence)
		if sErr != DerOK || stack.Pop() != DerOK {
			return cert, CertErrDER
		}
		exts, extErr := ParseExtensions(extSeq.Value, &stack)
		if extErr != ExtOK {
			return cert, CertErrExtensions
		}
		cert.Extensions = exts
	}

	if stack.Pop() != DerOK {
		return cert, CertErrDER
	}
	return cert, CertOK
}
