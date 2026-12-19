package main

import (
	"bytes"
	"encoding/binary"
)

var (
	gPktBuf [MaxPktBytes]byte
	gParsed RadiusPacket
	gEncPwd [64]byte
	gDecPwd [64]byte
)

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func appendAttr(buf []byte, pos int, atype uint8, val []byte) int {
	buf[pos] = atype
	buf[pos+1] = uint8(2 + len(val))
	copy(buf[pos+2:], val)
	return pos + 2 + len(val)
}

func appendAttrU32(buf []byte, pos int, atype uint8, v uint32) int {
	var tmp [4]byte
	binary.BigEndian.PutUint32(tmp[:], v)
	return appendAttr(buf, pos, atype, tmp[:])
}

func buildAccessRequest(id uint8, round int, secret []byte, reqAuth *[16]byte) int {
	for i := 0; i < 16; i++ {
		reqAuth[i] = byte((round*37 + i*19 + 0x5A) & 0xFF)
	}
	gPktBuf[0] = CodeAccessRequest
	gPktBuf[1] = id
	copy(gPktBuf[4:20], reqAuth[:])

	pos := 20
	uname := []byte("alice@corp.glorp.net")
	pos = appendAttr(gPktBuf[:], pos, AttrUserName, uname)

	plainPwd := []byte("S3cr3t-Passphrase-Wasm2!")
	plen := CryptUserPassword(gEncPwd[:], plainPwd, secret, *reqAuth)
	pos = appendAttr(gPktBuf[:], pos, AttrUserPassword, gEncPwd[:plen])

	pos = appendAttr(gPktBuf[:], pos, AttrNASIPAddress, []byte{10, 24, byte(round & 255), 1})
	pos = appendAttrU32(gPktBuf[:], pos, AttrNASPort, uint32(1000+round))
	pos = appendAttrU32(gPktBuf[:], pos, AttrServiceType, 2) // Framed

	// Multi-sub-TLV Cisco VSA (Vendor=9)
	var vsaCisco [40]byte
	binary.BigEndian.PutUint32(vsaCisco[0:4], VendorCisco)
	vpos := 4
	avpair := []byte("shell:priv-lvl=15")
	vsaCisco[vpos] = 1 // Cisco-AVPair
	vsaCisco[vpos+1] = uint8(2 + len(avpair))
	copy(vsaCisco[vpos+2:], avpair)
	vpos += 2 + len(avpair)
	vsaCisco[vpos] = 2 // Cisco-NAS-Port
	vsaCisco[vpos+1] = 6
	binary.BigEndian.PutUint32(vsaCisco[vpos+2:vpos+6], uint32(5000+round))
	vpos += 6
	pos = appendAttr(gPktBuf[:], pos, AttrVendorSpecific, vsaCisco[:vpos])

	// WISPr VSA (Vendor=14122) with Bandwidth-Max-Up + Bandwidth-Max-Down
	var vsaWispr [16]byte
	binary.BigEndian.PutUint32(vsaWispr[0:4], VendorWISPr)
	vsaWispr[4] = 7 // Bandwidth-Max-Up
	vsaWispr[5] = 6
	binary.BigEndian.PutUint32(vsaWispr[6:10], 100000000)
	vsaWispr[10] = 8 // Bandwidth-Max-Down
	vsaWispr[11] = 6
	binary.BigEndian.PutUint32(vsaWispr[12:16], 500000000)
	pos = appendAttr(gPktBuf[:], pos, AttrVendorSpecific, vsaWispr[:])

	// Message-Authenticator (Type 80, 16 bytes)
	maValOff := pos + 2
	var zeros [16]byte
	pos = appendAttr(gPktBuf[:], pos, AttrMessageAuthenticator, zeros[:])

	binary.BigEndian.PutUint16(gPktBuf[2:4], uint16(pos))
	ma := ComputeMessageAuth(gPktBuf[:pos], maValOff, secret)
	copy(gPktBuf[maValOff:maValOff+16], ma[:])
	return pos
}

func buildAccessAccept(id uint8, reqAuth [16]byte, secret []byte) int {
	gPktBuf[0] = CodeAccessAccept
	gPktBuf[1] = id
	copy(gPktBuf[4:20], reqAuth[:])
	pos := 20
	pos = appendAttrU32(gPktBuf[:], pos, AttrServiceType, 2)
	pos = appendAttrU32(gPktBuf[:], pos, AttrFramedProtocol, 1) // PPP
	pos = appendAttr(gPktBuf[:], pos, AttrFramedIPAddress, []byte{172, 20, 4, id})
	pos = appendAttrU32(gPktBuf[:], pos, AttrSessionTimeout, 3600)
	pos = appendAttr(gPktBuf[:], pos, AttrClass, []byte("tier=gold;qos=ef"))

	// 3GPP VSA (Vendor=10415)
	var vsa3gpp [20]byte
	binary.BigEndian.PutUint32(vsa3gpp[0:4], Vendor3GPP)
	vsa3gpp[4] = 1 // 3GPP-IMSI
	vsa3gpp[5] = 11
	copy(vsa3gpp[6:15], []byte("310260123"))
	vsa3gpp[15] = 22 // 3GPP-RAT-Type
	vsa3gpp[16] = 3
	vsa3gpp[17] = 6 // EUTRAN
	pos = appendAttr(gPktBuf[:], pos, AttrVendorSpecific, vsa3gpp[:18])

	maValOff := pos + 2
	var zeros [16]byte
	pos = appendAttr(gPktBuf[:], pos, AttrMessageAuthenticator, zeros[:])

	binary.BigEndian.PutUint16(gPktBuf[2:4], uint16(pos))
	ma := ComputeMessageAuth(gPktBuf[:pos], maValOff, secret)
	copy(gPktBuf[maValOff:maValOff+16], ma[:])
	respAuth := ComputeResponseAuth(gPktBuf[:pos], reqAuth, secret)
	copy(gPktBuf[4:20], respAuth[:])
	return pos
}

func buildAccountingRequest(id uint8, round int, secret []byte) int {
	gPktBuf[0] = CodeAccountingRequest
	gPktBuf[1] = id
	for i := 4; i < 20; i++ {
		gPktBuf[i] = 0
	}
	pos := 20
	pos = appendAttr(gPktBuf[:], pos, AttrUserName, []byte("alice@corp.glorp.net"))
	pos = appendAttrU32(gPktBuf[:], pos, AttrAcctStatusType, uint32(1+(round%3))) // Start/Stop/Interim
	pos = appendAttrU32(gPktBuf[:], pos, AttrAcctInputOctets, uint32(1048576+round*4096))
	pos = appendAttrU32(gPktBuf[:], pos, AttrAcctOutputOctets, uint32(8388608+round*16384))
	pos = appendAttr(gPktBuf[:], pos, AttrAcctSessionID, []byte("sess-0001-acct"))
	binary.BigEndian.PutUint16(gPktBuf[2:4], uint16(pos))
	var zeroAuth [16]byte
	acctAuth := ComputeResponseAuth(gPktBuf[:pos], zeroAuth, secret)
	copy(gPktBuf[4:20], acctAuth[:])
	return pos
}

//export benchmark
func benchmark() uint64 {
	secret := []byte("radius-shared-secret-glorp-v2")
	expectedPwd := []byte("S3cr3t-Passphrase-Wasm2!")
	var h uint64 = 14695981039346656037
	var reqAuth [16]byte

	for round := 0; round < 64; round++ {
		id := uint8(round & 0xFF)

		// 1. Access-Request: parse, verify Message-Authenticator, decrypt User-Password, inspect VSAs
		n1 := buildAccessRequest(id, round, secret, &reqAuth)
		if !gParsed.Parse(gPktBuf[:n1]) || gParsed.MAOffset < 0 {
			return 0xDEAD0001
		}
		gotMA := ComputeMessageAuth(gPktBuf[:n1], gParsed.MAOffset, secret)
		if !bytes.Equal(gotMA[:], gPktBuf[gParsed.MAOffset:gParsed.MAOffset+16]) {
			return 0xDEAD0002
		}
		pwdAttr, ok := gParsed.FindFirst(AttrUserPassword)
		if !ok {
			return 0xDEAD0003
		}
		dlen := DecryptUserPassword(gDecPwd[:], gPktBuf[pwdAttr.ValOff:int(pwdAttr.ValOff)+int(pwdAttr.Len)], secret, gParsed.Authenticator)
		if !bytes.Equal(gDecPwd[:dlen], expectedPwd) {
			return 0xDEAD0004
		}
		h = fnv64(h, uint64(gParsed.AttrCount))
		h = fnv64(h, uint64(gParsed.VSACount))
		for v := 0; v < gParsed.VSACount; v++ {
			sub := gParsed.VSAs[v]
			h = fnv64(h, uint64(sub.VendorID)^uint64(sub.SubType))
			for k := 0; k < int(sub.SubLen); k++ {
				h = fnv64(h, uint64(gPktBuf[int(sub.ValOff)+k]))
			}
		}

		// 2. Access-Accept: parse, verify Response Authenticator & Message-Authenticator
		n2 := buildAccessAccept(id, reqAuth, secret)
		if !gParsed.Parse(gPktBuf[:n2]) || gParsed.MAOffset < 0 {
			return 0xDEAD0005
		}
		expResp := ComputeResponseAuth(gPktBuf[:n2], reqAuth, secret)
		if !bytes.Equal(expResp[:], gParsed.Authenticator[:]) {
			return 0xDEAD0006
		}
		// RFC 2869 §5.14: Message-Authenticator in Access-Accept uses Request Authenticator in header[4:20]
		copy(gPktBuf[4:20], reqAuth[:])
		gotMA2 := ComputeMessageAuth(gPktBuf[:n2], gParsed.MAOffset, secret)
		copy(gPktBuf[4:20], gParsed.Authenticator[:])
		if !bytes.Equal(gotMA2[:], gPktBuf[gParsed.MAOffset:gParsed.MAOffset+16]) {
			return 0xDEAD0007
		}
		for i := 0; i < 16; i++ {
			h = fnv64(h, uint64(gParsed.Authenticator[i]))
		}

		// 3. Accounting-Request: parse and verify RFC 2866 Request Authenticator
		n3 := buildAccountingRequest(id, round, secret)
		if !gParsed.Parse(gPktBuf[:n3]) {
			return 0xDEAD0008
		}
		var zeroAuth [16]byte
		expAcct := ComputeResponseAuth(gPktBuf[:n3], zeroAuth, secret)
		if !bytes.Equal(expAcct[:], gParsed.Authenticator[:]) {
			return 0xDEAD0009
		}
		h = fnv64(h, uint64(gParsed.AttrCount))
	}

	return h
}

func main() {}
