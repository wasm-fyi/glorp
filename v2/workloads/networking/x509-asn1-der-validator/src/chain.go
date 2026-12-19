package main

import (
	"bytes"
	"encoding/binary"
)

const (
	ChainOK = iota
	ChainErrEmpty
	ChainErrParse
	ChainErrExpired
	ChainErrIssuerMismatch
	ChainErrAKIMismatch
	ChainErrNotCA
	ChainErrKeyUsage
	ChainErrPathLen
	ChainErrSAN
	ChainErrEKU
	ChainErrRootNotSelfSigned
)

// ValidateChain checks chain[0] (leaf) -> chain[1..n-2] (intermediates) -> chain[n-1] (trust anchor root).
func ValidateChain(rawChain [][]byte, nowUnix int64, hostDNS string, hostIP []byte) (uint64, int) {
	if len(rawChain) < 2 {
		return 0, ChainErrEmpty
	}

	certs := make([]X509Cert, len(rawChain))
	for i, raw := range rawChain {
		c, err := ParseX509Certificate(raw)
		if err != CertOK {
			return 0, ChainErrParse
		}
		if nowUnix < c.NotBefore || nowUnix > c.NotAfter {
			return 0, ChainErrExpired
		}
		certs[i] = c
	}

	// Verify trust anchor root is self-issued CA
	root := &certs[len(certs)-1]
	if !bytes.Equal(root.IssuerRaw, root.SubjectRaw) {
		return 0, ChainErrRootNotSelfSigned
	}
	if !root.Extensions.HasBasicConstraints || !root.Extensions.IsCA {
		return 0, ChainErrNotCA
	}
	if root.Extensions.HasKeyUsage && (root.Extensions.KeyUsage&KeyUsageKeyCertSign) == 0 {
		return 0, ChainErrKeyUsage
	}

	// Verify leaf SAN & EKU
	leaf := &certs[0]
	if leaf.Extensions.IsCA {
		return 0, ChainErrNotCA
	}
	if len(hostDNS) > 0 && !MatchHostDNS(&leaf.Extensions, hostDNS) {
		return 0, ChainErrSAN
	}
	if len(hostIP) > 0 && !MatchHostIP(&leaf.Extensions, hostIP) {
		return 0, ChainErrSAN
	}
	if leaf.Extensions.HasExtKeyUsage && !leaf.Extensions.EkuServerAuth {
		return 0, ChainErrEKU
	}

	// Verify parent-child links & BasicConstraints pathLenConstraint bottom-up
	// pathLenConstraint at depth i applies to number of non-self-issued CA certs below i (which is i - 1).
	for i := 0; i < len(certs)-1; i++ {
		child := &certs[i]
		parent := &certs[i+1]

		if !bytes.Equal(child.IssuerRaw, parent.SubjectRaw) {
			return 0, ChainErrIssuerMismatch
		}
		if child.Extensions.HasAKI && parent.Extensions.HasSKI {
			if child.Extensions.AKILen != parent.Extensions.SKILen ||
				!bytes.Equal(child.Extensions.AKI[:child.Extensions.AKILen], parent.Extensions.SKI[:parent.Extensions.SKILen]) {
				return 0, ChainErrAKIMismatch
			}
		}
		if !parent.Extensions.HasBasicConstraints || !parent.Extensions.IsCA {
			return 0, ChainErrNotCA
		}
		if !parent.Extensions.HasKeyUsage || (parent.Extensions.KeyUsage&KeyUsageKeyCertSign) == 0 {
			return 0, ChainErrKeyUsage
		}
		// Number of intermediate CAs below parent is i (since index 0 is leaf)
		if parent.Extensions.HasPathLen && int64(i) > parent.Extensions.PathLen {
			return 0, ChainErrPathLen
		}
	}

	var digest uint64 = 14695981039346656037
	for i := range certs {
		w0 := binary.LittleEndian.Uint64(certs[i].TbsHash[0:8])
		w1 := binary.LittleEndian.Uint64(certs[i].SpkiHash[0:8])
		digest = (digest ^ w0) * 1099511628211
		digest = (digest ^ w1) * 1099511628211
		digest = (digest ^ uint64(certs[i].RsaModulusBits)) * 1099511628211
	}
	return digest, ChainOK
}
