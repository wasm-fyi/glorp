package main

var (
	gCompWire   [maxWireSize]byte
	gUncompWire [maxWireSize]byte
	gTable      CompressionTable
	gMsg        DnsMessage
	gDecoded    DnsMessage
)

func setRec(r *DnsRecord, typ, class uint16, ttl uint32, hasT, hasT2 bool, pref, weight, port uint16, serial uint32) {
	r.Type = typ
	r.Class = class
	r.TTL = ttl
	r.HasTarget = hasT
	r.HasTarget2 = hasT2
	r.Pref = pref
	r.Weight = weight
	r.Port = port
	r.Serial = serial
	r.TxtLen = 0
}

func buildWorkloadMessage(idx int, msg *DnsMessage) {
	zones := [3]string{
		"us-east-1.prod.mesh.example.org.",
		"eu-west-1.prod.mesh.example.org.",
		"ap-south-1.staging.mesh.example.org.",
	}
	z := zones[idx%3]

	msg.Reset()
	msg.ID = uint16(0x4100 + idx)
	msg.Flags = 0x8180

	msg.QCount = 2
	msg.Questions[0].Name.SetConcat("api-gateway.", z)
	msg.Questions[0].QType = TypeSRV
	msg.Questions[0].Class = ClassIN
	msg.Questions[1].Name.SetConcat("edge-ingress.", z)
	msg.Questions[1].QType = TypeA
	msg.Questions[1].Class = ClassIN

	msg.AnCount = 4
	setRec(&msg.Answers[0], TypeCNAME, ClassIN, 60, true, false, 0, 0, 0, 0)
	msg.Answers[0].Name.SetConcat("api-gateway.", z)
	msg.Answers[0].Target.SetConcat("lb-primary.", z)

	setRec(&msg.Answers[1], TypeSRV, ClassIN, 30, true, false, 10, 50, 8443, 0)
	msg.Answers[1].Name.SetConcat("lb-primary.", z)
	msg.Answers[1].Target.SetConcat("pod-01.az-a.", z)

	setRec(&msg.Answers[2], TypeSRV, ClassIN, 30, true, false, 10, 50, 8443, 0)
	msg.Answers[2].Name.SetConcat("lb-primary.", z)
	msg.Answers[2].Target.SetConcat("pod-02.az-b.", z)

	setRec(&msg.Answers[3], TypeMX, ClassIN, 300, true, false, 5, 0, 0, 0)
	msg.Answers[3].Name.SetConcat("mail.", z)
	msg.Answers[3].Target.SetConcat("mx1.relay.", z)

	msg.NsCount = 3
	setRec(&msg.Authority[0], TypeNS, ClassIN, 3600, true, false, 0, 0, 0, 0)
	msg.Authority[0].Name.SetString(z)
	msg.Authority[0].Target.SetConcat("ns1.dns.", z)

	setRec(&msg.Authority[1], TypeNS, ClassIN, 3600, true, false, 0, 0, 0, 0)
	msg.Authority[1].Name.SetString(z)
	msg.Authority[1].Target.SetConcat("ns2.dns.", z)

	setRec(&msg.Authority[2], TypeSOA, ClassIN, 900, true, true, 0, 0, 0, uint32(2026121800+idx))
	msg.Authority[2].Name.SetString(z)
	msg.Authority[2].Target.SetConcat("ns1.dns.", z)
	msg.Authority[2].Target2.SetConcat("hostmaster.", z)

	msg.ArCount = 4
	setRec(&msg.Additional[0], TypeA, ClassIN, 30, false, false, 0, 0, 0, 0)
	msg.Additional[0].IP4 = [4]byte{10, 20, byte(idx + 1), 11}
	msg.Additional[0].Name.SetConcat("pod-01.az-a.", z)

	setRec(&msg.Additional[1], TypeA, ClassIN, 30, false, false, 0, 0, 0, 0)
	msg.Additional[1].IP4 = [4]byte{10, 20, byte(idx + 1), 12}
	msg.Additional[1].Name.SetConcat("pod-02.az-b.", z)

	setRec(&msg.Additional[2], TypeAAAA, ClassIN, 3600, false, false, 0, 0, 0, 0)
	msg.Additional[2].IP6 = [16]byte{0x20, 0x01, 0x0d, 0xb8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, byte(idx + 1)}
	msg.Additional[2].Name.SetConcat("ns1.dns.", z)

	setRec(&msg.Additional[3], TypeTXT, ClassIN, 300, false, false, 0, 0, 0, 0)
	msg.Additional[3].TxtLen = 13
	msg.Additional[3].Name.SetConcat("ns2.dns.", z)
	copy(msg.Additional[3].Txt[:], "v=mesh-dns-v2")
}

func checkPointerLoopRejection() bool {
	bad := [18]byte{
		0x12, 0x34, 0x01, 0x00,
		0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01,
	}
	var nb NameBuf
	_, ok := DecodeDnsName(bad[:], 12, &nb)
	return !ok
}

func verifyRecordsMatch(orig *[maxRecords]DnsRecord, dec *[maxRecords]DnsRecord, count int) bool {
	for i := 0; i < count; i++ {
		if !EqualFoldName(&orig[i].Name, &dec[i].Name) ||
			orig[i].Type != dec[i].Type ||
			orig[i].TTL != dec[i].TTL {
			return false
		}
		if orig[i].HasTarget && (!dec[i].HasTarget || !EqualFoldName(&orig[i].Target, &dec[i].Target)) {
			return false
		}
		if orig[i].HasTarget2 && (!dec[i].HasTarget2 || !EqualFoldName(&orig[i].Target2, &dec[i].Target2)) {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !checkPointerLoopRejection() {
		return 0xDEAD000800000001
	}

	var digest uint64 = 0xcbf29ce484222325
	totalUncompressed := 0
	totalCompressed := 0

	for i := 0; i < 16; i++ {
		buildWorkloadMessage(i, &gMsg)
		ulen := EncodeDnsMessage(&gMsg, gUncompWire[:], &gTable, false)
		clen := EncodeDnsMessage(&gMsg, gCompWire[:], &gTable, true)
		if ulen <= 0 || clen <= 0 || clen >= ulen {
			return 0xDEAD000800000002
		}
		totalUncompressed += ulen
		totalCompressed += clen

		if !DecodeDnsMessage(gCompWire[:clen], &gDecoded) {
			return 0xDEAD000800000003
		}
		if gDecoded.QCount != gMsg.QCount || gDecoded.AnCount != gMsg.AnCount ||
			gDecoded.NsCount != gMsg.NsCount || gDecoded.ArCount != gMsg.ArCount {
			return 0xDEAD000800000004
		}
		for q := 0; q < gMsg.QCount; q++ {
			if !EqualFoldName(&gMsg.Questions[q].Name, &gDecoded.Questions[q].Name) {
				return 0xDEAD000800000005
			}
		}
		if !verifyRecordsMatch(&gMsg.Answers, &gDecoded.Answers, gMsg.AnCount) ||
			!verifyRecordsMatch(&gMsg.Authority, &gDecoded.Authority, gMsg.NsCount) ||
			!verifyRecordsMatch(&gMsg.Additional, &gDecoded.Additional, gMsg.ArCount) {
			return 0xDEAD000800000006
		}

		h := HashBytes64(gCompWire[:clen])
		digest ^= h
		digest *= 0x100000001b3
		digest ^= uint64(clen) | (uint64(ulen) << 16)
	}

	if totalCompressed*100 >= totalUncompressed*65 {
		return 0xDEAD000800000007
	}

	return digest
}
