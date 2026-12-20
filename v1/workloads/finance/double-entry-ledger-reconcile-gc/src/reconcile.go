package main

import "sort"

type glSorter struct {
	r *Reconciler
}

func (s *glSorter) Len() int { return s.r.numGL }
func (s *glSorter) Swap(i, j int) {
	s.r.glItems[i], s.r.glItems[j] = s.r.glItems[j], s.r.glItems[i]
}
func (s *glSorter) Less(i, j int) bool {
	a, b := &s.r.glItems[i], &s.r.glItems[j]
	if a.Day != b.Day {
		return a.Day < b.Day
	}
	if a.Amount != b.Amount {
		return a.Amount < b.Amount
	}
	return a.RefID < b.RefID
}

type bankSorter struct {
	r *Reconciler
}

func (s *bankSorter) Len() int { return s.r.numBank }
func (s *bankSorter) Swap(i, j int) {
	s.r.bankLines[i], s.r.bankLines[j] = s.r.bankLines[j], s.r.bankLines[i]
}
func (s *bankSorter) Less(i, j int) bool {
	a, b := &s.r.bankLines[i], &s.r.bankLines[j]
	if a.Day != b.Day {
		return a.Day < b.Day
	}
	if a.Amount != b.Amount {
		return a.Amount < b.Amount
	}
	return a.RefID < b.RefID
}

const (
	maxCashLines = 512
	maxBankLines = 512
)

type CashItem struct {
	Day     uint32
	Amount  int64 // signed USD cents (+receipt, -disbursement)
	RefID   uint32
	Matched bool
}

type BankLine struct {
	Day       uint32
	Amount    int64 // signed USD cents
	RefID     uint32
	BatchHint uint32
	Matched   bool
}

type ReconcileResult struct {
	ExactMatched      uint32
	RefDateMatched    uint32
	BatchMatched      uint32
	FeeAdjusted       uint32
	UnmatchedGLCount  uint32
	UnmatchedBankCnt  uint32
	GLNetCash         int64
	BankNetCash       int64
	ReconciledDiff    int64
}

type Reconciler struct {
	glItems   [maxCashLines]CashItem
	bankLines [maxBankLines]BankLine
	numGL     int
	numBank   int
	glS       glSorter
	bankS     bankSorter
}

func (r *Reconciler) Reset() {
	r.numGL = 0
	r.numBank = 0
	r.glS.r = r
	r.bankS.r = r
}

func (r *Reconciler) ExtractCashGL(l *Ledger, cashAcctID uint32) {
	for e := uint32(0); e < l.NumEntry; e++ {
		ent := &l.Entries[e]
		for k := uint16(0); k < ent.LegCount; k++ {
			leg := &l.Legs[ent.LegStart+uint32(k)]
			if leg.AccountID != cashAcctID || r.numGL >= maxCashLines {
				continue
			}
			amt := leg.NativeAmt
			if leg.IsCredit {
				amt = -amt
			}
			r.glItems[r.numGL] = CashItem{
				Day:     ent.Day,
				Amount:  amt,
				RefID:   leg.RefID,
				Matched: false,
			}
			r.numGL++
		}
	}
}

func (r *Reconciler) AddBankLine(day uint32, amt int64, refID, batchHint uint32) {
	if r.numBank >= maxBankLines {
		return
	}
	r.bankLines[r.numBank] = BankLine{
		Day:       day,
		Amount:    amt,
		RefID:     refID,
		BatchHint: batchHint,
		Matched:   false,
	}
	r.numBank++
}

func absDiffU32(a, b uint32) uint32 {
	if a >= b {
		return a - b
	}
	return b - a
}

func (r *Reconciler) Reconcile(bankFeeTolerance int64) ReconcileResult {
	var res ReconcileResult

	// Sort GL items and Bank lines deterministically by (Day, Amount, RefID) using stdlib sort.Sort
	glSlice := r.glItems[:r.numGL]
	bankSlice := r.bankLines[:r.numBank]

	r.glS.r = r
	r.bankS.r = r
	sort.Sort(&r.glS)
	sort.Sort(&r.bankS)

	for i := range glSlice {
		res.GLNetCash += glSlice[i].Amount
	}
	for j := range bankSlice {
		res.BankNetCash += bankSlice[j].Amount
	}

	// Pass 1: Exact 1-to-1 match on RefID + Amount within +/- 3 clearing days
	for i := range glSlice {
		if glSlice[i].Matched {
			continue
		}
		for j := range bankSlice {
			if bankSlice[j].Matched {
				continue
			}
			if glSlice[i].RefID == bankSlice[j].RefID &&
				glSlice[i].Amount == bankSlice[j].Amount &&
				absDiffU32(glSlice[i].Day, bankSlice[j].Day) <= 3 {
				glSlice[i].Matched = true
				bankSlice[j].Matched = true
				res.ExactMatched++
				break
			}
		}
	}

	// Pass 2: Many-to-1 batch settlement matching (up to 4 GL items with matching BatchHint/window summing to 1 bank line)
	for j := range bankSlice {
		if bankSlice[j].Matched {
			continue
		}
		var candIdx [16]int
		nCand := 0
		for i := range glSlice {
			if glSlice[i].Matched {
				continue
			}
			if absDiffU32(glSlice[i].Day, bankSlice[j].Day) <= 4 && nCand < 16 {
				if bankSlice[j].BatchHint != 0 && (glSlice[i].RefID/100) == bankSlice[j].BatchHint {
					candIdx[nCand] = i
					nCand++
				}
			}
		}
		if nCand >= 2 {
			var sum int64
			for k := 0; k < nCand; k++ {
				sum += glSlice[candIdx[k]].Amount
			}
			if sum == bankSlice[j].Amount {
				for k := 0; k < nCand; k++ {
					glSlice[candIdx[k]].Matched = true
				}
				bankSlice[j].Matched = true
				res.BatchMatched++
			}
		}
	}

	// Pass 3: Amount + clearing window match without matching RefID (checks/wires with bank ref reassignment)
	for i := range glSlice {
		if glSlice[i].Matched {
			continue
		}
		for j := range bankSlice {
			if bankSlice[j].Matched {
				continue
			}
			if glSlice[i].Amount == bankSlice[j].Amount &&
				absDiffU32(glSlice[i].Day, bankSlice[j].Day) <= 5 {
				glSlice[i].Matched = true
				bankSlice[j].Matched = true
				res.RefDateMatched++
				break
			}
		}
	}

	// Pass 4: Fee-adjusted match (bank deducted small wire fee within tolerance)
	var feeAdjTotal int64
	for i := range glSlice {
		if glSlice[i].Matched {
			continue
		}
		for j := range bankSlice {
			if bankSlice[j].Matched {
				continue
			}
			diff := glSlice[i].Amount - bankSlice[j].Amount
			if diff > 0 && diff <= bankFeeTolerance &&
				absDiffU32(glSlice[i].Day, bankSlice[j].Day) <= 3 &&
				glSlice[i].RefID == bankSlice[j].RefID {
				glSlice[i].Matched = true
				bankSlice[j].Matched = true
				res.FeeAdjusted++
				feeAdjTotal += diff
				break
			}
		}
	}

	var inTransitGL, unrecordedBank int64
	for i := range glSlice {
		if !glSlice[i].Matched {
			res.UnmatchedGLCount++
			inTransitGL += glSlice[i].Amount
		}
	}
	for j := range bankSlice {
		if !bankSlice[j].Matched {
			res.UnmatchedBankCnt++
			unrecordedBank += bankSlice[j].Amount
		}
	}
	// Adjusted GL cash == Adjusted Bank cash check:
	// (GLNetCash - feeAdjTotal - inTransitGL) - (BankNetCash - unrecordedBank) == 0
	adjGL := res.GLNetCash - feeAdjTotal - inTransitGL
	adjBank := res.BankNetCash - unrecordedBank
	res.ReconciledDiff = adjGL - adjBank
	return res
}
