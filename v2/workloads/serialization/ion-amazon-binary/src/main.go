package main

var (
	gWriter   IonWriter
	gReader   IonReader
	gEncSym   SymbolTable
	gDecList  [128]IonDecimalVal
	gCoeffBuf [128][8]byte
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9E3779B97F4A7C15
	z := *state
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	return z ^ (z >> 31)
}

func verifyIonSpecVectors() bool {
	// Verify Ion 1.0 BVM, NOP pads, VarInt/VarUInt, and Decimal roundtrip
	gEncSym.ResetToSystem()
	gWriter.Reset()
	gWriter.WriteBVM()
	gWriter.WriteNopPad(4)
	gWriter.WriteValue(&gEncSym, IonVal{
		Type:        IonDecimal,
		Annotations: []string{"$ion_1_0"},
		Dec:         IonDecimalVal{Neg: true, Exp: -3, Coeff: []byte{0x04, 0xD2}}, // -1.234
	})
	wire := gWriter.Bytes()
	if len(wire) < 10 || wire[0] != 0xE0 || wire[1] != 0x01 || wire[2] != 0x00 || wire[3] != 0xEA || wire[4] != 0x03 {
		return false
	}
	gReader.Reset(wire)
	v, ok := gReader.ReadValue(len(wire))
	if !ok || v.Type != IonDecimal || !v.Dec.Neg || v.Dec.Exp != -3 || len(v.Dec.Coeff) != 2 || v.Dec.Coeff[0] != 0x04 || v.Dec.Coeff[1] != 0xD2 {
		return false
	}
	return len(v.Annotations) == 1 && v.Annotations[0] == "$ion_1_0"
}

//export benchmark
func benchmark() uint64 {
	if !verifyIonSpecVectors() {
		return 0xDEAD0001
	}

	gEncSym.ResetToSystem()
	gEncSym.AddImport("acme.telemetry", 1, 12)
	gEncSym.AddImport("acme.ledger", 2, 10)
	localExtras := []string{
		"batch_seq", "shard_key", "checksum_tag", "invoice_id",
		"settlement_batch", "audit_event", "high_precision_rate", "tags",
	}
	for i := 0; i < len(localExtras); i++ {
		gEncSym.AddLocalSymbol(localExtras[i])
	}

	gWriter.Reset()
	gWriter.WriteBVM()
	gWriter.WriteSymbolTable(&gEncSym)
	gWriter.WriteNopPad(3)

	rng := uint64(0x494F4E313042494E)
	currencies := []string{"USD", "EUR", "JPY", "BTC"}
	statuses := []string{"ok", "degraded", "timeout"}
	regions := []string{"us-east", "eu-west", "ap-northeast", "us-west"}

	var encCount int
	var decIdx int
	var expectedHashes [48]uint64

	// Encode 48 rich Ion structs with shared+local symbols, high-precision decimals,
	// timestamps, annotations, lists, SExps, blobs, and periodic NOP pads.
	for i := 0; i < 48; i++ {
		r0 := splitmix64(&rng)
		r1 := splitmix64(&rng)

		c0 := &gCoeffBuf[decIdx]
		c0[0] = byte((r0 >> 24) & 0xFF)
		c0[1] = byte((r0 >> 16) & 0xFF)
		c0[2] = byte((r0 >> 8) & 0xFF)
		c0[3] = byte(r0 & 0xFF)
		c0[4] = byte((r1 >> 16) & 0xFF)
		c0[5] = byte((r1 >> 8) & 0xFF)
		if c0[0] == 0 {
			c0[0] = 0x19
		}
		amtDec := IonDecimalVal{
			Neg:   (i % 7) == 0,
			Exp:   -6 - int32(i&3),
			Coeff: c0[:6],
		}
		gDecList[decIdx] = amtDec
		decIdx++

		c1 := &gCoeffBuf[decIdx]
		c1[0] = byte(1 + (r1 & 0x7F))
		c1[1] = byte((r1 >> 8) & 0xFF)
		c1[2] = byte((r1 >> 16) & 0xFF)
		feeDec := IonDecimalVal{
			Neg:   false,
			Exp:   -4,
			Coeff: c1[:3],
		}
		gDecList[decIdx] = feeDec
		decIdx++

		doc := IonVal{
			Type:        IonStruct,
			Annotations: []string{"audit_event"},
			Fields: []IonField{
				{Key: "batch_seq", Val: IonVal{Type: IonInt, U64: uint64(1000 + i)}},
				{Key: "service", Val: IonVal{Type: IonSymbol, Sym: statuses[i%3]}},
				{Key: "region", Val: IonVal{Type: IonString, Str: regions[i&3]}},
				{Key: "currency", Val: IonVal{Type: IonSymbol, Sym: currencies[i&3]}},
				{Key: "amount", Val: IonVal{Type: IonDecimal, Dec: amtDec}},
				{Key: "fee", Val: IonVal{Type: IonDecimal, Dec: feeDec}},
				{Key: "cpu_pct", Val: IonVal{Type: IonFloat, F64: 12.5 + float64(r0&255)*0.25}},
				{Key: "ok", Val: IonVal{Type: IonBool, B: (i & 1) == 0}},
				{Key: "settled_at", Val: IonVal{
					Type: IonTimestamp,
					TS: IonTimestampVal{
						OffsetMin: 0,
						Year:      2026,
						Month:     12,
						Day:       uint8(1 + (i % 28)),
						Hour:      uint8(i % 24),
						Minute:    uint8((i * 7) % 60),
						Second:    uint8((i * 13) % 60),
						FracExp:   -3,
						FracCoeff: int64(r0 & 999),
					},
				}},
				{Key: "tags", Val: IonVal{
					Type: IonSExp,
					Items: []IonVal{
						{Type: IonSymbol, Sym: "region_eu"},
						{Type: IonInt, NegBig: (i & 1) == 1, U64: uint64(40 + i*3)},
						{Type: IonBlob, Bytes: []byte{byte(i), byte(r0), byte(r0 >> 8), byte(r1)}},
					},
				}},
			},
		}

		expectedHashes[i] = hashIonVal(14695981039346656037, doc)
		gWriter.WriteValue(&gEncSym, doc)
		if (i & 7) == 7 {
			gWriter.WriteNopPad(2 + (i & 3))
		}
		encCount++
	}

	wire := gWriter.Bytes()
	h := fnv1aBytes(14695981039346656037, wire)

	// Decode full Ion stream from BVM + $ion_symbol_table + values + NOP pads
	gReader.Reset(wire)
	var decDecimals [96]IonDecimalVal
	decDecCnt := 0
	for i := 0; i < encCount; i++ {
		val, ok := gReader.ReadValue(len(wire))
		if !ok {
			return 0xDEAD0002
		}
		dh := hashIonVal(14695981039346656037, val)
		if dh != expectedHashes[i] {
			return 0xDEAD0003
		}
		h = fnv1a64(h, dh)
		for f := 0; f < len(val.Fields); f++ {
			if val.Fields[f].Val.Type == IonDecimal && decDecCnt < len(decDecimals) {
				decDecimals[decDecCnt] = val.Fields[f].Val.Dec
				decDecCnt++
			}
		}
	}

	// Verify exact high-precision math/big decimal summation matches encoded decimals
	encSum := decimalScaledSumCheck(gDecList[:decIdx])
	decSum := decimalScaledSumCheck(decDecimals[:decDecCnt])
	if encSum != decSum {
		return 0xDEAD0004
	}
	h = fnv1a64(h, decSum)
	return h
}

func main() {}
