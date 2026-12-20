package main

import (
	"encoding/binary"
	"hash/crc32"
)

type AccountType uint8

const (
	AcctAsset AccountType = iota
	AcctLiability
	AcctEquity
	AcctRevenue
	AcctExpense
)

type Currency uint8

const (
	CcyUSD Currency = iota
	CcyEUR
	CcyGBP
	CcyJPY
	CcyCHF
	numCurrencies
)

const (
	acctMapCap     = 256 // power of 2
	maxEntries     = 1024
	maxLegs        = 4096
	acctCashUSD    = 1010
	acctCashEUR    = 1020
	acctCashGBP    = 1030
	acctBankFeeExp = 6210
	acctFxAdj      = 6900
)

type AccountEntry struct {
	Occupied    bool
	AccountID   uint32
	Type        AccountType
	Ccy         Currency
	NativeBal   int64 // debit-positive in account's native minor units
	FuncDebit   int64 // functional USD cents
	FuncCredit  int64 // functional USD cents
	PostingCnt  uint32
}

type AccountMap struct {
	slots [acctMapCap]AccountEntry
	count uint32
}

func (m *AccountMap) Reset() {
	for i := range m.slots {
		m.slots[i] = AccountEntry{}
	}
	m.count = 0
}

func hashAcct(id uint32) uint32 {
	x := id * 0x9e3779b1
	return x ^ (x >> 16)
}

func (m *AccountMap) Register(id uint32, typ AccountType, ccy Currency) bool {
	idx := hashAcct(id) & (acctMapCap - 1)
	for step := 0; step < acctMapCap; step++ {
		s := &m.slots[idx]
		if !s.Occupied {
			s.Occupied = true
			s.AccountID = id
			s.Type = typ
			s.Ccy = ccy
			m.count++
			return true
		}
		if s.AccountID == id {
			return s.Type == typ && s.Ccy == ccy
		}
		idx = (idx + 1) & (acctMapCap - 1)
	}
	return false
}

func (m *AccountMap) Lookup(id uint32) *AccountEntry {
	idx := hashAcct(id) & (acctMapCap - 1)
	for step := 0; step < acctMapCap; step++ {
		s := &m.slots[idx]
		if !s.Occupied {
			return nil
		}
		if s.AccountID == id {
			return s
		}
		idx = (idx + 1) & (acctMapCap - 1)
	}
	return nil
}

type PostingLeg struct {
	AccountID uint32
	Ccy       Currency
	IsCredit  bool
	NativeAmt int64 // > 0 in native minor units
	FuncAmt   int64 // translated USD cents (> 0)
	RefID     uint32
}

type JournalEntry struct {
	Seq       uint32
	Day       uint32
	LegStart  uint32
	LegCount  uint16
	BatchKey  uint32
	ChainCRC  uint32
	ChainFNV  uint64
}

type FXRates struct {
	// Scaled by 1_000_000: USD minor units per 1 native minor unit
	// e.g. USD=1_000_000; JPY (0 decimals -> USD cents = *100/rate): 1 JPY = 0.65 cents => 650_000
	PerUnitMicro [numCurrencies]int64
}

func roundDiv(num, den int64) int64 {
	if num >= 0 {
		return (num + den/2) / den
	}
	return (num - den/2) / den
}

func translateToUSD(amt int64, ccy Currency, rates FXRates) int64 {
	if ccy == CcyUSD {
		return amt
	}
	return roundDiv(amt*rates.PerUnitMicro[ccy], 1_000_000)
}

type Ledger struct {
	Accounts  AccountMap
	Entries   [maxEntries]JournalEntry
	Legs      [maxLegs]PostingLeg
	scratch   [16]PostingLeg
	hashBuf   [512]byte
	NumEntry  uint32
	NumLeg    uint32
	TailCRC   uint32
	TailFNV   uint64
	Rejected  uint32
	FxPlugCnt uint32
}

func (l *Ledger) Reset() {
	l.Accounts.Reset()
	l.NumEntry = 0
	l.NumLeg = 0
	l.TailCRC = 0
	l.TailFNV = 14695981039346656037
	l.Rejected = 0
	l.FxPlugCnt = 0
}

func (l *Ledger) PostEntry(day uint32, batchKey uint32, inputLegs []PostingLeg, rates FXRates) bool {
	if len(inputLegs) < 2 || l.NumEntry >= maxEntries || int(l.NumLeg)+len(inputLegs)+1 > maxLegs {
		l.Rejected++
		return false
	}

	var funcDebit, funcCredit int64
	var nativeNet [numCurrencies]int64
	sameCcy := true
	firstCcy := inputLegs[0].Ccy

	if len(inputLegs) > 15 {
		l.Rejected++
		return false
	}

	for i, leg := range inputLegs {
		if leg.NativeAmt <= 0 {
			l.Rejected++
			return false
		}
		acct := l.Accounts.Lookup(leg.AccountID)
		if acct == nil || acct.Ccy != leg.Ccy {
			l.Rejected++
			return false
		}
		if leg.Ccy != firstCcy {
			sameCcy = false
		}
		fAmt := translateToUSD(leg.NativeAmt, leg.Ccy, rates)
		if fAmt <= 0 {
			fAmt = 1
		}
		leg.FuncAmt = fAmt
		l.scratch[i] = leg
		if leg.IsCredit {
			funcCredit += fAmt
			nativeNet[leg.Ccy] -= leg.NativeAmt
		} else {
			funcDebit += fAmt
			nativeNet[leg.Ccy] += leg.NativeAmt
		}
	}

	nLegs := len(inputLegs)
	if sameCcy {
		// Strict native currency balance required when all legs share one currency
		if nativeNet[firstCcy] != 0 || funcDebit != funcCredit {
			l.Rejected++
			return false
		}
	} else {
		diff := funcDebit - funcCredit
		if diff < 0 {
			diff = -diff
		}
		// Allow small FX translation rounding variance (<= 5 cents) by posting automatic FX rounding plug
		if diff > 5 {
			l.Rejected++
			return false
		}
		if diff > 0 {
			plugCredit := funcDebit > funcCredit
			l.scratch[nLegs] = PostingLeg{
				AccountID: acctFxAdj,
				Ccy:       CcyUSD,
				IsCredit:  plugCredit,
				NativeAmt: diff,
				FuncAmt:   diff,
				RefID:     batchKey,
			}
			nLegs++
			l.FxPlugCnt++
		}
	}

	// Commit legs to immutable journal and update account balances
	startLeg := l.NumLeg
	for i := 0; i < nLegs; i++ {
		leg := l.scratch[i]
		l.Legs[l.NumLeg] = leg
		l.NumLeg++
		acct := l.Accounts.Lookup(leg.AccountID)
		acct.PostingCnt++
		if leg.IsCredit {
			acct.NativeBal -= leg.NativeAmt
			acct.FuncCredit += leg.FuncAmt
		} else {
			acct.NativeBal += leg.NativeAmt
			acct.FuncDebit += leg.FuncAmt
		}
	}

	// Compute tamper-evident CRC32-IEEE + FNV-1a chain digest over prevDigest + seq + day + legs
	pos := 0
	binary.LittleEndian.PutUint32(l.hashBuf[pos:pos+4], l.TailCRC)
	pos += 4
	binary.LittleEndian.PutUint64(l.hashBuf[pos:pos+8], l.TailFNV)
	pos += 8
	binary.LittleEndian.PutUint32(l.hashBuf[pos:pos+4], l.NumEntry+1)
	pos += 4
	binary.LittleEndian.PutUint32(l.hashBuf[pos:pos+4], day)
	pos += 4
	binary.LittleEndian.PutUint16(l.hashBuf[pos:pos+2], uint16(nLegs))
	pos += 2
	binary.LittleEndian.PutUint32(l.hashBuf[pos:pos+4], batchKey)
	pos += 4
	for i := 0; i < nLegs; i++ {
		leg := l.scratch[i]
		binary.LittleEndian.PutUint32(l.hashBuf[pos:pos+4], leg.AccountID)
		l.hashBuf[pos+4] = byte(leg.Ccy)
		if leg.IsCredit {
			l.hashBuf[pos+5] = 1
		} else {
			l.hashBuf[pos+5] = 0
		}
		l.hashBuf[pos+6] = 0
		l.hashBuf[pos+7] = 0
		binary.LittleEndian.PutUint64(l.hashBuf[pos+8:pos+16], uint64(leg.NativeAmt))
		binary.LittleEndian.PutUint64(l.hashBuf[pos+16:pos+24], uint64(leg.FuncAmt))
		binary.LittleEndian.PutUint32(l.hashBuf[pos+24:pos+28], leg.RefID)
		pos += 28
	}
	nextCRC := crc32.ChecksumIEEE(l.hashBuf[:pos])
	nextFNV := l.TailFNV
	for i := 0; i < pos; i++ {
		nextFNV ^= uint64(l.hashBuf[i])
		nextFNV *= 1099511628211
	}

	l.Entries[l.NumEntry] = JournalEntry{
		Seq:      l.NumEntry + 1,
		Day:      day,
		LegStart: startLeg,
		LegCount: uint16(nLegs),
		BatchKey: batchKey,
		ChainCRC: nextCRC,
		ChainFNV: nextFNV,
	}
	l.TailCRC = nextCRC
	l.TailFNV = nextFNV
	l.NumEntry++
	return true
}

type TrialBalance struct {
	TotalDebits  int64
	TotalCredits int64
	Assets       int64
	Liabilities  int64
	Equity       int64
	Revenue      int64
	Expenses     int64
	Balanced     bool
}

func (l *Ledger) VerifyTrialBalance() TrialBalance {
	var tb TrialBalance
	for i := range l.Accounts.slots {
		s := &l.Accounts.slots[i]
		if !s.Occupied {
			continue
		}
		tb.TotalDebits += s.FuncDebit
		tb.TotalCredits += s.FuncCredit
		netDebit := s.FuncDebit - s.FuncCredit
		switch s.Type {
		case AcctAsset:
			tb.Assets += netDebit
		case AcctLiability:
			tb.Liabilities -= netDebit
		case AcctEquity:
			tb.Equity -= netDebit
		case AcctRevenue:
			tb.Revenue -= netDebit
		case AcctExpense:
			tb.Expenses += netDebit
		}
	}
	// Accounting identity: Assets == Liabilities + Equity + (Revenue - Expenses)
	netIncome := tb.Revenue - tb.Expenses
	tb.Balanced = (tb.TotalDebits == tb.TotalCredits) &&
		(tb.Assets == tb.Liabilities+tb.Equity+netIncome)
	return tb
}
