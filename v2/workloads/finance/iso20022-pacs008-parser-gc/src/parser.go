package main

import (
	"bytes"
	"hash/crc32"
	"sort"
	"strconv"
)

type TxRecord struct {
	EndToEndID [24]byte
	EndToEndLn uint8
	UETR       [36]byte
	DbtrIBAN   [32]byte
	DbtrIBANLn uint8
	CdtrIBAN   [32]byte
	CdtrIBANLn uint8
	DbtrBIC    [11]byte
	DbtrBICLn  uint8
	CdtrBIC    [11]byte
	CdtrBICLn  uint8
	CcyIdx     int8
	AmountMin  int64
	Valid      bool
}

type Pacs008Summary struct {
	HeaderValid    bool
	XmlWellFormed  bool
	DeclaredNbTxs  int
	ParsedNbTxs    int
	ValidNbTxs     int
	InvalidIBANs   int
	InvalidBICs    int
	InvalidUETRs   int
	DeclaredSumMin int64
	ParsedSumMin   [5]int64
	CtrlSumMatched bool
	AuditCRC32     uint32
}

type Camt053Summary struct {
	XmlWellFormed bool
	Balanced      bool
	CcyIdx        int8
	OpenBalMin    int64
	CloseBalMin   int64
	CreditSumMin  int64
	DebitSumMin   int64
	EntryCount    int
	AuditCRC32    uint32
}

type tagFrame struct {
	name [32]byte
	len  uint8
}

type xmlCursor struct {
	data  []byte
	pos   int
	depth int
	stack [16]tagFrame
}

func (c *xmlCursor) pushTag(raw []byte) bool {
	if c.depth >= 16 || len(raw) == 0 {
		return false
	}
	n := len(raw)
	if n > 32 {
		n = 32
	}
	copy(c.stack[c.depth].name[:n], raw[:n])
	c.stack[c.depth].len = uint8(n)
	c.depth++
	return true
}

func (c *xmlCursor) popTag(raw []byte) bool {
	if c.depth <= 0 {
		return false
	}
	top := &c.stack[c.depth-1]
	n := len(raw)
	if n > 32 {
		n = 32
	}
	if int(top.len) != n || !bytes.Equal(top.name[:n], raw[:n]) {
		return false
	}
	c.depth--
	return true
}

func (c *xmlCursor) pathHas(a, b string) bool {
	if c.depth < 2 {
		return false
	}
	t0 := c.stack[c.depth-2].name[:c.stack[c.depth-2].len]
	t1 := c.stack[c.depth-1].name[:c.stack[c.depth-1].len]
	return bytes.Equal(t0, []byte(a)) && bytes.Equal(t1, []byte(b))
}

func (c *xmlCursor) topIs(a string) bool {
	if c.depth < 1 {
		return false
	}
	t := c.stack[c.depth-1].name[:c.stack[c.depth-1].len]
	return bytes.Equal(t, []byte(a))
}

func extractAttrCcy(attrs []byte) int8 {
	idx := bytes.Index(attrs, []byte(`Ccy="`))
	if idx < 0 || idx+8 >= len(attrs) {
		return -1
	}
	if attrs[idx+8] != '"' {
		return -1
	}
	return int8(CurrencyCode(attrs[idx+5 : idx+8]))
}

func stripTagPrefix(name []byte) []byte {
	if colon := bytes.IndexByte(name, ':'); colon >= 0 {
		return name[colon+1:]
	}
	return name
}

// ParsePacs008 streams an ISO 20022 pacs.008.001.08 XML payload and validates all transactions.
func ParsePacs008(xml []byte, txs []TxRecord, out *Pacs008Summary) {
	*out = Pacs008Summary{}
	cur := xmlCursor{data: xml}
	n := len(xml)

	var curTx TxRecord
	inTx := false
	inGrpHdr := false
	txCap := len(txs)
	txIdx := 0
	var curAmtCcy int8 = -1
	var ctrlSumRaw [32]byte
	var ctrlSumLen int
	var crcAcc uint32 = 0x12345678

	for cur.pos < n {
		lt := bytes.IndexByte(xml[cur.pos:], '<')
		if lt < 0 {
			break
		}
		text := bytes.TrimSpace(xml[cur.pos : cur.pos+lt])
		cur.pos += lt + 1
		if cur.pos >= n {
			return
		}

		// Handle XML declaration <?...?> or comment <!--...-->
		if xml[cur.pos] == '?' {
			end := bytes.Index(xml[cur.pos:], []byte("?>"))
			if end < 0 {
				return
			}
			cur.pos += end + 2
			continue
		}
		if bytes.HasPrefix(xml[cur.pos:], []byte("!--")) {
			end := bytes.Index(xml[cur.pos:], []byte("-->"))
			if end < 0 {
				return
			}
			cur.pos += end + 3
			continue
		}

		gt := bytes.IndexByte(xml[cur.pos:], '>')
		if gt < 0 {
			return
		}
		tagContent := bytes.TrimSpace(xml[cur.pos : cur.pos+gt])
		cur.pos += gt + 1
		if len(tagContent) == 0 {
			return
		}

		if tagContent[0] == '/' {
			closeName := stripTagPrefix(bytes.TrimSpace(tagContent[1:]))
			if len(text) > 0 {
				if inGrpHdr {
					if cur.topIs("NbOfTxs") {
						if v, err := strconv.Atoi(string(text)); err == nil {
							out.DeclaredNbTxs = v
						}
					} else if cur.topIs("CtrlSum") {
						l := len(text)
						if l > 32 {
							l = 32
						}
						copy(ctrlSumRaw[:l], text[:l])
						ctrlSumLen = l
					}
				} else if inTx {
					if cur.topIs("EndToEndId") {
						l := len(text)
						if l > 24 {
							l = 24
						}
						copy(curTx.EndToEndID[:l], text[:l])
						curTx.EndToEndLn = uint8(l)
					} else if cur.topIs("UETR") {
						if ValidateUETR(text) {
							copy(curTx.UETR[:], bytes.TrimSpace(text))
						} else {
							out.InvalidUETRs++
							curTx.Valid = false
						}
					} else if cur.topIs("IntrBkSttlmAmt") {
						curTx.CcyIdx = curAmtCcy
						if amt, ok := ParseAmountMinor(text, int(curAmtCcy)); ok && amt > 0 {
							curTx.AmountMin = amt
						} else {
							curTx.Valid = false
						}
					} else if cur.pathHas("DbtrAgt", "BICFI") || (cur.depth >= 3 && bytes.Equal(cur.stack[cur.depth-3].name[:cur.stack[cur.depth-3].len], []byte("DbtrAgt")) && cur.topIs("BICFI")) {
						b := bytes.TrimSpace(text)
						if ValidateBIC(b) {
							copy(curTx.DbtrBIC[:len(b)], b)
							curTx.DbtrBICLn = uint8(len(b))
						} else {
							out.InvalidBICs++
							curTx.Valid = false
						}
					} else if cur.pathHas("CdtrAgt", "BICFI") || (cur.depth >= 3 && bytes.Equal(cur.stack[cur.depth-3].name[:cur.stack[cur.depth-3].len], []byte("CdtrAgt")) && cur.topIs("BICFI")) {
						b := bytes.TrimSpace(text)
						if ValidateBIC(b) {
							copy(curTx.CdtrBIC[:len(b)], b)
							curTx.CdtrBICLn = uint8(len(b))
						} else {
							out.InvalidBICs++
							curTx.Valid = false
						}
					} else if cur.depth >= 3 && bytes.Equal(cur.stack[cur.depth-3].name[:cur.stack[cur.depth-3].len], []byte("DbtrAcct")) && cur.topIs("IBAN") {
						b := bytes.TrimSpace(text)
						if ValidateIBAN(b) {
							copy(curTx.DbtrIBAN[:len(b)], b)
							curTx.DbtrIBANLn = uint8(len(b))
						} else {
							out.InvalidIBANs++
							curTx.Valid = false
						}
					} else if cur.depth >= 3 && bytes.Equal(cur.stack[cur.depth-3].name[:cur.stack[cur.depth-3].len], []byte("CdtrAcct")) && cur.topIs("IBAN") {
						b := bytes.TrimSpace(text)
						if ValidateIBAN(b) {
							copy(curTx.CdtrIBAN[:len(b)], b)
							curTx.CdtrIBANLn = uint8(len(b))
						} else {
							out.InvalidIBANs++
							curTx.Valid = false
						}
					}
				}
			}

			if !cur.popTag(closeName) {
				return
			}
			if bytes.Equal(closeName, []byte("GrpHdr")) {
				inGrpHdr = false
			} else if bytes.Equal(closeName, []byte("CdtTrfTxInf")) {
				inTx = false
				out.ParsedNbTxs++
				if curTx.CcyIdx >= 0 && curTx.DbtrIBANLn > 0 && curTx.CdtrIBANLn > 0 && curTx.DbtrBICLn > 0 && curTx.CdtrBICLn > 0 && curTx.AmountMin > 0 && curTx.Valid {
					out.ValidNbTxs++
					out.ParsedSumMin[curTx.CcyIdx] += curTx.AmountMin
				}
				crcAcc = crc32.Update(crcAcc, crc32.IEEETable, curTx.UETR[:])
				crcAcc = crc32.Update(crcAcc, crc32.IEEETable, curTx.DbtrIBAN[:curTx.DbtrIBANLn])
				if txIdx < txCap {
					txs[txIdx] = curTx
					txIdx++
				}
			}
		} else {
			selfClosing := tagContent[len(tagContent)-1] == '/'
			if selfClosing {
				tagContent = bytes.TrimSpace(tagContent[:len(tagContent)-1])
			}
			sp := bytes.IndexAny(tagContent, " \t\r\n")
			var openName []byte
			var attrs []byte
			if sp >= 0 {
				openName = stripTagPrefix(tagContent[:sp])
				attrs = tagContent[sp+1:]
			} else {
				openName = stripTagPrefix(tagContent)
			}
			if selfClosing {
				continue
			}
			if !cur.pushTag(openName) {
				return
			}
			if bytes.Equal(openName, []byte("GrpHdr")) {
				inGrpHdr = true
			} else if bytes.Equal(openName, []byte("CdtTrfTxInf")) {
				inTx = true
				curTx = TxRecord{CcyIdx: -1, Valid: true}
			} else if bytes.Equal(openName, []byte("IntrBkSttlmAmt")) {
				curAmtCcy = extractAttrCcy(attrs)
			}
		}
	}

	if cur.depth != 0 {
		return
	}
	out.XmlWellFormed = true
	out.HeaderValid = out.DeclaredNbTxs > 0 && out.DeclaredNbTxs == out.ParsedNbTxs

	// Reconcile declared CtrlSum against sum across active currencies
	totalParsed := out.ParsedSumMin[0] + out.ParsedSumMin[1] + out.ParsedSumMin[2] + out.ParsedSumMin[3] + out.ParsedSumMin[4]*100
	if ctrlSumLen > 0 {
		if sumMin, ok := ParseAmountMinor(ctrlSumRaw[:ctrlSumLen], 0); ok {
			out.DeclaredSumMin = sumMin
			out.CtrlSumMatched = (sumMin == totalParsed) && out.HeaderValid && out.ValidNbTxs == out.ParsedNbTxs
		}
	}
	// Sort valid transaction amounts for canonical settlement order audit
	if txIdx > 1 {
		sort.Slice(txs[:txIdx], func(i, j int) bool {
			if txs[i].CcyIdx != txs[j].CcyIdx {
				return txs[i].CcyIdx < txs[j].CcyIdx
			}
			return txs[i].AmountMin < txs[j].AmountMin
		})
		for i := 0; i < txIdx; i++ {
			crcAcc = crc32.Update(crcAcc, crc32.IEEETable, txs[i].CdtrIBAN[:txs[i].CdtrIBANLn])
		}
	}
	out.AuditCRC32 = crcAcc
}

// ParseCamt053 streams an ISO 20022 camt.053.001.08 bank statement and reconciles OPBD + CRDT - DBIT == CLBD.
func ParseCamt053(xml []byte, out *Camt053Summary) {
	*out = Camt053Summary{CcyIdx: -1}
	cur := xmlCursor{data: xml}
	n := len(xml)

	inBal := false
	inNtry := false
	var balType byte // 'O' for OPBD, 'C' for CLBD
	var balAmt int64
	var balCcy int8 = -1
	var ntryAmt int64
	var ntryCcy int8 = -1
	var ntryCredit bool
	var crcAcc uint32 = 0x87654321

	for cur.pos < n {
		lt := bytes.IndexByte(xml[cur.pos:], '<')
		if lt < 0 {
			break
		}
		text := bytes.TrimSpace(xml[cur.pos : cur.pos+lt])
		cur.pos += lt + 1
		if cur.pos >= n {
			return
		}
		if xml[cur.pos] == '?' {
			end := bytes.Index(xml[cur.pos:], []byte("?>"))
			if end < 0 {
				return
			}
			cur.pos += end + 2
			continue
		}
		gt := bytes.IndexByte(xml[cur.pos:], '>')
		if gt < 0 {
			return
		}
		tagContent := bytes.TrimSpace(xml[cur.pos : cur.pos+gt])
		cur.pos += gt + 1
		if len(tagContent) == 0 {
			return
		}

		if tagContent[0] == '/' {
			closeName := stripTagPrefix(bytes.TrimSpace(tagContent[1:]))
			if len(text) > 0 {
				if inBal {
					if cur.topIs("Cd") {
						if bytes.Equal(text, []byte("OPBD")) {
							balType = 'O'
						} else if bytes.Equal(text, []byte("CLBD")) {
							balType = 'C'
						}
					} else if cur.topIs("Amt") {
						if v, ok := ParseAmountMinor(text, int(balCcy)); ok {
							balAmt = v
						}
					}
				} else if inNtry {
					if cur.topIs("Amt") {
						if v, ok := ParseAmountMinor(text, int(ntryCcy)); ok {
							ntryAmt = v
						}
					} else if cur.topIs("CdtDbtInd") {
						ntryCredit = bytes.Equal(text, []byte("CRDT"))
					}
				}
			}
			if !cur.popTag(closeName) {
				return
			}
			if bytes.Equal(closeName, []byte("Bal")) {
				inBal = false
				out.CcyIdx = balCcy
				if balType == 'O' {
					out.OpenBalMin = balAmt
				} else if balType == 'C' {
					out.CloseBalMin = balAmt
				}
				crcAcc = crc32.Update(crcAcc, crc32.IEEETable, closeName)
			} else if bytes.Equal(closeName, []byte("Ntry")) {
				inNtry = false
				out.EntryCount++
				if ntryCredit {
					out.CreditSumMin += ntryAmt
				} else {
					out.DebitSumMin += ntryAmt
				}
			}
		} else {
			sp := bytes.IndexAny(tagContent, " \t\r\n")
			var openName, attrs []byte
			if sp >= 0 {
				openName = stripTagPrefix(tagContent[:sp])
				attrs = tagContent[sp+1:]
			} else {
				openName = stripTagPrefix(tagContent)
			}
			if !cur.pushTag(openName) {
				return
			}
			if bytes.Equal(openName, []byte("Bal")) {
				inBal = true
				balType = 0
				balAmt = 0
				balCcy = -1
			} else if bytes.Equal(openName, []byte("Ntry")) {
				inNtry = true
				ntryAmt = 0
				ntryCcy = -1
				ntryCredit = true
			} else if bytes.Equal(openName, []byte("Amt")) {
				if inBal {
					balCcy = extractAttrCcy(attrs)
				} else if inNtry {
					ntryCcy = extractAttrCcy(attrs)
				}
			}
		}
	}

	if cur.depth != 0 {
		return
	}
	out.XmlWellFormed = true
	out.Balanced = (out.OpenBalMin + out.CreditSumMin - out.DebitSumMin) == out.CloseBalMin
	out.AuditCRC32 = crcAcc
}
