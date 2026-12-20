package main

import (
	"encoding/binary"
)

var (
	gXmlBuf [32768]byte
	gTxBuf  [32]TxRecord
)

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

type xmlWriter struct {
	buf []byte
	pos int
}

func (w *xmlWriter) writeStr(s string) {
	n := copy(w.buf[w.pos:], s)
	w.pos += n
}

func (w *xmlWriter) writeBytes(b []byte) {
	n := copy(w.buf[w.pos:], b)
	w.pos += n
}

func (w *xmlWriter) writeUint(v int) {
	var tmp [20]byte
	i := len(tmp)
	if v == 0 {
		i--
		tmp[i] = '0'
	} else {
		for v > 0 {
			i--
			tmp[i] = byte('0' + v%10)
			v /= 10
		}
	}
	w.writeBytes(tmp[i:])
}

func (w *xmlWriter) writeMinorAmt(minor int64, isJpy bool) {
	if isJpy {
		w.writeUint(int(minor))
		return
	}
	whole := minor / 100
	frac := minor % 100
	w.writeUint(int(whole))
	w.writeStr(".")
	w.buf[w.pos] = byte('0' + frac/10)
	w.buf[w.pos+1] = byte('0' + frac%10)
	w.pos += 2
}

func makeValidIBAN(rng *uint64, out *[22]byte, corrupt bool) int {
	// Generate valid German 22-char IBAN: DEkk + 18 digits
	var bban [18]byte
	for i := 0; i < 18; i++ {
		*rng = *rng*6364136223846793005 + 1442695040888963407
		bban[i] = byte('0' + ((*rng >> 32) % 10))
	}
	c0, c1 := ComputeIBANCheckDigits([2]byte{'D', 'E'}, bban[:])
	if corrupt {
		if c1 == '9' {
			c1 = '0'
		} else {
			c1++
		}
	}
	out[0] = 'D'
	out[1] = 'E'
	out[2] = c0
	out[3] = c1
	copy(out[4:], bban[:])
	return 22
}

func makeValidUETR(rng *uint64, out *[36]byte) {
	const hex = "0123456789abcdef"
	for i := 0; i < 36; i++ {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			out[i] = '-'
			continue
		}
		*rng = *rng*6364136223846793005 + 1442695040888963407
		nib := (*rng >> 28) & 15
		if i == 14 {
			out[i] = '4'
		} else if i == 19 {
			out[i] = hex[8|(nib&3)]
		} else {
			out[i] = hex[nib]
		}
	}
}

func buildPacs008Batch(batchIdx int, nTx int, injectFault bool) int {
	w := xmlWriter{buf: gXmlBuf[:], pos: 0}
	rng := uint64(0x5041435330303801) ^ uint64(batchIdx+1)*0x9e3779b97f4a7c15
	ccys := [5]string{"EUR", "USD", "GBP", "CHF", "EUR"}
	bics := [4]string{"DEUTDEFFXXX", "BNPAFRPPXXX", "CHASUS33XXX", "UBSWCHZH80A"}

	var ctrlSum int64
	var amts [24]int64
	for i := 0; i < nTx; i++ {
		rng = rng*6364136223846793005 + 1442695040888963407
		amts[i] = 1050 + int64((rng>>20)%2500000)
		ctrlSum += amts[i]
	}

	w.writeStr(`<?xml version="1.0" encoding="UTF-8"?>`)
	w.writeStr(`<Document xmlns="urn:iso:std:iso:20022:tech:xsd:pacs.008.001.08"><FIToFICstmrCdtTrf>`)
	w.writeStr(`<GrpHdr><MsgId>MSG20261218-`)
	w.writeUint(batchIdx)
	w.writeStr(`</MsgId><NbOfTxs>`)
	w.writeUint(nTx)
	w.writeStr(`</NbOfTxs><CtrlSum>`)
	w.writeMinorAmt(ctrlSum, false)
	w.writeStr(`</CtrlSum></GrpHdr>`)

	var ibanBuf [22]byte
	var uetrBuf [36]byte
	for i := 0; i < nTx; i++ {
		ccy := ccys[(batchIdx+i)%5]
		dbic := bics[(batchIdx+i)%4]
		cbic := bics[(batchIdx+i+1)%4]

		w.writeStr(`<CdtTrfTxInf><PmtId><EndToEndId>E2E-`)
		w.writeUint(batchIdx*100 + i)
		w.writeStr(`</EndToEndId><UETR>`)
		makeValidUETR(&rng, &uetrBuf)
		w.writeBytes(uetrBuf[:])
		w.writeStr(`</UETR></PmtId><IntrBkSttlmAmt Ccy="`)
		w.writeStr(ccy)
		w.writeStr(`">`)
		w.writeMinorAmt(amts[i], false)
		w.writeStr(`</IntrBkSttlmAmt><DbtrAgt><FinInstnId><BICFI>`)
		w.writeStr(dbic)
		w.writeStr(`</BICFI></FinInstnId></DbtrAgt><DbtrAcct><Id><IBAN>`)
		corrupt := injectFault && i == nTx-1
		ln := makeValidIBAN(&rng, &ibanBuf, corrupt)
		w.writeBytes(ibanBuf[:ln])
		w.writeStr(`</IBAN></Id></DbtrAcct><CdtrAgt><FinInstnId><BICFI>`)
		w.writeStr(cbic)
		w.writeStr(`</BICFI></FinInstnId></CdtrAgt><CdtrAcct><Id><IBAN>`)
		ln2 := makeValidIBAN(&rng, &ibanBuf, false)
		w.writeBytes(ibanBuf[:ln2])
		w.writeStr(`</IBAN></Id></CdtrAcct></CdtTrfTxInf>`)
	}
	w.writeStr(`</FIToFICstmrCdtTrf></Document>`)
	return w.pos
}

func buildCamt053Statement(batchIdx int, nEntries int) int {
	w := xmlWriter{buf: gXmlBuf[:], pos: 0}
	rng := uint64(0x43414D5430353301) ^ uint64(batchIdx+1)*0xbf58476d1ce4e5b9
	openBal := int64(50000000)
	curBal := openBal

	w.writeStr(`<?xml version="1.0" encoding="UTF-8"?>`)
	w.writeStr(`<Document><BkToCstmrStmt><Stmt><Id>STMT-`)
	w.writeUint(batchIdx)
	w.writeStr(`</Id><Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">`)
	w.writeMinorAmt(openBal, false)
	w.writeStr(`</Amt></Bal>`)

	for i := 0; i < nEntries; i++ {
		rng = rng*6364136223846793005 + 1442695040888963407
		amt := int64(500 + (rng>>24)%200000)
		isCredit := ((rng >> 16) & 1) == 0
		if !isCredit && curBal-amt < 0 {
			isCredit = true
		}
		if isCredit {
			curBal += amt
		} else {
			curBal -= amt
		}
		w.writeStr(`<Ntry><Amt Ccy="EUR">`)
		w.writeMinorAmt(amt, false)
		w.writeStr(`</Amt><CdtDbtInd>`)
		if isCredit {
			w.writeStr(`CRDT`)
		} else {
			w.writeStr(`DBIT`)
		}
		w.writeStr(`</CdtDbtInd></Ntry>`)
	}

	w.writeStr(`<Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">`)
	w.writeMinorAmt(curBal, false)
	w.writeStr(`</Amt></Bal></Stmt></BkToCstmrStmt></Document>`)
	return w.pos
}

func verifyKAT() bool {
	// 1. Known real-world ISO 13616 IBANs + negative check-digit corruption
	if !ValidateIBAN([]byte("DE89370400440532013000")) ||
		!ValidateIBAN([]byte("GB29NWBK60161331926819")) ||
		!ValidateIBAN([]byte("FR1420041010050500013M02606")) ||
		!ValidateIBAN([]byte("CH9300762011623852957")) {
		return false
	}
	if ValidateIBAN([]byte("DE89370400440532013001")) || ValidateIBAN([]byte("DE8937040044053201300")) {
		return false
	}

	// 2. ISO 9362 BIC & RFC 4122 UUID v4 UETR
	if !ValidateBIC([]byte("DEUTDEFF")) || !ValidateBIC([]byte("CHASUS33XXX")) || ValidateBIC([]byte("1234DEFF")) {
		return false
	}
	if !ValidateUETR([]byte("f47ac10b-58cc-4372-a567-0e02b2c3d479")) || ValidateUETR([]byte("f47ac10b-58cc-3372-a567-0e02b2c3d479")) {
		return false
	}

	// 3. Valid pacs.008 & malformed XML detection
	nXml := buildPacs008Batch(0, 4, false)
	var sum Pacs008Summary
	ParsePacs008(gXmlBuf[:nXml], gTxBuf[:], &sum)
	if !sum.XmlWellFormed || !sum.HeaderValid || !sum.CtrlSumMatched || sum.ValidNbTxs != 4 {
		return false
	}

	// Fault-injected IBAN batch must record exactly 1 invalid IBAN
	nBad := buildPacs008Batch(1, 4, true)
	ParsePacs008(gXmlBuf[:nBad], gTxBuf[:], &sum)
	if !sum.XmlWellFormed || sum.InvalidIBANs != 1 || sum.ValidNbTxs != 3 || sum.CtrlSumMatched {
		return false
	}

	// 4. camt.053 balance reconciliation
	nStmt := buildCamt053Statement(0, 12)
	var st Camt053Summary
	ParseCamt053(gXmlBuf[:nStmt], &st)
	if !st.XmlWellFormed || !st.Balanced || st.EntryCount != 12 {
		return false
	}

	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)
	var sum Pacs008Summary
	var st Camt053Summary
	var scratch [8]byte

	for batch := 0; batch < 12; batch++ {
		fault := (batch % 4) == 3
		nXml := buildPacs008Batch(batch, 20, fault)
		ParsePacs008(gXmlBuf[:nXml], gTxBuf[:], &sum)

		h = fnv64(h, uint64(sum.ValidNbTxs))
		h = fnv64(h, uint64(sum.InvalidIBANs))
		h = fnv64(h, uint64(sum.DeclaredSumMin))
		h = fnv64(h, uint64(sum.AuditCRC32))
		for c := 0; c < 5; c++ {
			binary.LittleEndian.PutUint64(scratch[:], uint64(sum.ParsedSumMin[c]))
			h = fnv64(h, uint64(sum.ParsedSumMin[c]))
		}

		nStmt := buildCamt053Statement(batch, 32)
		ParseCamt053(gXmlBuf[:nStmt], &st)
		h = fnv64(h, uint64(st.OpenBalMin))
		h = fnv64(h, uint64(st.CloseBalMin))
		h = fnv64(h, uint64(st.CreditSumMin))
		h = fnv64(h, uint64(st.DebitSumMin))
		h = fnv64(h, uint64(st.AuditCRC32))
	}

	return h
}
