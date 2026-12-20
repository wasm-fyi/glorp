package main

var (
	gLedger  Ledger
	gRecon   Reconciler
	gLegsBuf [4]PostingLeg
)

func main() {}

func fnv1a64(h, v uint64) uint64 {
	for s := 0; s < 64; s += 8 {
		h ^= (v >> uint(s)) & 0xFF
		h *= 1099511628211
	}
	return h
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func setupChart(l *Ledger) {
	l.Accounts.Register(acctCashUSD, AcctAsset, CcyUSD)
	l.Accounts.Register(acctCashEUR, AcctAsset, CcyEUR)
	l.Accounts.Register(acctCashGBP, AcctAsset, CcyGBP)
	l.Accounts.Register(1200, AcctAsset, CcyUSD)     // Accounts Receivable USD
	l.Accounts.Register(1210, AcctAsset, CcyEUR)     // Accounts Receivable EUR
	l.Accounts.Register(2010, AcctLiability, CcyUSD) // Accounts Payable USD
	l.Accounts.Register(2020, AcctLiability, CcyGBP) // Accounts Payable GBP
	l.Accounts.Register(3000, AcctEquity, CcyUSD)    // Owner's Capital
	l.Accounts.Register(4000, AcctRevenue, CcyUSD)   // Product Revenue
	l.Accounts.Register(4010, AcctRevenue, CcyEUR)   // EU Sales Revenue
	l.Accounts.Register(5000, AcctExpense, CcyUSD)   // COGS
	l.Accounts.Register(6100, AcctExpense, CcyUSD)   // Cloud & Hosting
	l.Accounts.Register(acctBankFeeExp, AcctExpense, CcyUSD)
	l.Accounts.Register(acctFxAdj, AcctExpense, CcyUSD)
}

func verifyLedgerInvariants() bool {
	gLedger.Reset()
	gRecon.Reset()
	setupChart(&gLedger)

	rates := FXRates{
		PerUnitMicro: [numCurrencies]int64{
			1_000_000, // USD
			1_085_000, // EUR -> 1.085 USD
			1_270_000, // GBP -> 1.270 USD
			6_500,     // JPY
			1_130_000, // CHF
		},
	}

	// 1. Unbalanced entry must be rejected without mutating balances or chain
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 10000, RefID: 1}
	gLegsBuf[1] = PostingLeg{AccountID: 3000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 9500, RefID: 1}
	if gLedger.PostEntry(1, 1, gLegsBuf[:2], rates) {
		return false
	}
	if gLedger.NumEntry != 0 || gLedger.Rejected != 1 {
		return false
	}

	// 2. Balanced equity injection + multi-currency EUR sale
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 500_000, RefID: 10}
	gLegsBuf[1] = PostingLeg{AccountID: 3000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 500_000, RefID: 10}
	if !gLedger.PostEntry(1, 10, gLegsBuf[:2], rates) {
		return false
	}
	gLegsBuf[0] = PostingLeg{AccountID: acctCashEUR, Ccy: CcyEUR, IsCredit: false, NativeAmt: 10_000, RefID: 11}
	gLegsBuf[1] = PostingLeg{AccountID: 4010, Ccy: CcyEUR, IsCredit: true, NativeAmt: 10_000, RefID: 11}
	if !gLedger.PostEntry(2, 11, gLegsBuf[:2], rates) {
		return false
	}

	tb := gLedger.VerifyTrialBalance()
	if !tb.Balanced || tb.Assets != 500_000+10_850 || tb.Equity != 500_000 || tb.Revenue != 10_850 {
		return false
	}

	// 3. Reconciliation KAT: 1 exact + 2-item batch + 1 fee-adjusted + 1 in-transit
	gRecon.ExtractCashGL(&gLedger, acctCashUSD)
	// Add 2 more GL receipts in same batch 200
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 12_000, RefID: 20001}
	gLegsBuf[1] = PostingLeg{AccountID: 4000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 12_000, RefID: 20001}
	gLedger.PostEntry(3, 200, gLegsBuf[:2], rates)
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 18_000, RefID: 20002}
	gLegsBuf[1] = PostingLeg{AccountID: 4000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 18_000, RefID: 20002}
	gLedger.PostEntry(3, 200, gLegsBuf[:2], rates)
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 25_000, RefID: 30001}
	gLegsBuf[1] = PostingLeg{AccountID: 4000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 25_000, RefID: 30001}
	gLedger.PostEntry(4, 300, gLegsBuf[:2], rates)

	gRecon.Reset()
	gRecon.ExtractCashGL(&gLedger, acctCashUSD)
	gRecon.AddBankLine(1, 500_000, 10, 0)     // exact match
	gRecon.AddBankLine(4, 30_000, 99999, 200) // batch match for 12_000 + 18_000
	gRecon.AddBankLine(5, 24_750, 30001, 0)   // fee-adjusted (-250 cents)
	res := gRecon.Reconcile(500)
	return res.ExactMatched == 1 && res.BatchMatched == 1 && res.FeeAdjusted == 1 && res.ReconciledDiff == 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyLedgerInvariants() {
		return 0xDEAD0001
	}

	gLedger.Reset()
	gRecon.Reset()
	setupChart(&gLedger)

	rates := FXRates{
		PerUnitMicro: [numCurrencies]int64{
			1_000_000,
			1_087_400,
			1_268_200,
			6_480,
			1_129_500,
		},
	}

	// Opening capitalization
	gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: 25_000_000, RefID: 100}
	gLegsBuf[1] = PostingLeg{AccountID: acctCashEUR, Ccy: CcyEUR, IsCredit: false, NativeAmt: 5_000_000, RefID: 101}
	gLegsBuf[2] = PostingLeg{AccountID: 3000, Ccy: CcyUSD, IsCredit: true, NativeAmt: 30_437_000, RefID: 102}
	if !gLedger.PostEntry(1, 1, gLegsBuf[:3], rates) {
		return 0xDEAD0002
	}

	rng := uint64(0x202612180201)
	var batchCounter uint32 = 500
	for day := uint32(2); day <= 90; day++ {
		// Slight daily FX drift
		if day%7 == 0 {
			delta := int64((splitmix64(&rng) % 7000)) - 3500
			rates.PerUnitMicro[CcyEUR] += delta
			rates.PerUnitMicro[CcyGBP] -= delta / 2
		}

		// 1. Batch customer cash receipts (3-item batch every 2nd day)
		if day%2 == 0 {
			batchCounter++
			for k := uint32(0); k < 3; k++ {
				amt := int64(5000 + (splitmix64(&rng) % 45000))
				ref := batchCounter*100 + k + 1
				gLegsBuf[0] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: amt, RefID: ref}
				gLegsBuf[1] = PostingLeg{AccountID: 4000, Ccy: CcyUSD, IsCredit: true, NativeAmt: amt, RefID: ref}
				gLedger.PostEntry(day, batchCounter, gLegsBuf[:2], rates)
			}
		}

		// 2. Vendor bill & settlement
		billAmt := int64(3000 + (splitmix64(&rng) % 25000))
		refPay := 80000 + day*10
		gLegsBuf[0] = PostingLeg{AccountID: 6100, Ccy: CcyUSD, IsCredit: false, NativeAmt: billAmt, RefID: refPay}
		gLegsBuf[1] = PostingLeg{AccountID: 2010, Ccy: CcyUSD, IsCredit: true, NativeAmt: billAmt, RefID: refPay}
		gLedger.PostEntry(day, refPay, gLegsBuf[:2], rates)

		gLegsBuf[0] = PostingLeg{AccountID: 2010, Ccy: CcyUSD, IsCredit: false, NativeAmt: billAmt, RefID: refPay + 1}
		gLegsBuf[1] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: true, NativeAmt: billAmt, RefID: refPay + 1}
		gLedger.PostEntry(day+1, refPay+1, gLegsBuf[:2], rates)

		// 3. EUR receivable & revenue + cross-currency settlement
		eurAmt := int64(4000 + (splitmix64(&rng) % 18000))
		eurRef := 90000 + day*10
		gLegsBuf[0] = PostingLeg{AccountID: 1210, Ccy: CcyEUR, IsCredit: false, NativeAmt: eurAmt, RefID: eurRef}
		gLegsBuf[1] = PostingLeg{AccountID: 4010, Ccy: CcyEUR, IsCredit: true, NativeAmt: eurAmt, RefID: eurRef}
		gLedger.PostEntry(day, eurRef, gLegsBuf[:2], rates)

		// Settle 50% in USD + 50% in EUR (tests multi-currency FX translation + plug)
		eurHalf := eurAmt / 2
		usdHalf := translateToUSD(eurAmt-eurHalf, CcyEUR, rates)
		gLegsBuf[0] = PostingLeg{AccountID: acctCashEUR, Ccy: CcyEUR, IsCredit: false, NativeAmt: eurHalf, RefID: eurRef + 1}
		gLegsBuf[1] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: false, NativeAmt: usdHalf, RefID: eurRef + 2}
		gLegsBuf[2] = PostingLeg{AccountID: 1210, Ccy: CcyEUR, IsCredit: true, NativeAmt: eurAmt, RefID: eurRef + 3}
		gLedger.PostEntry(day, eurRef+1, gLegsBuf[:3], rates)

		// 4. Periodic intentional malformed entry (must be rejected)
		if day%15 == 0 {
			gLegsBuf[0] = PostingLeg{AccountID: 5000, Ccy: CcyUSD, IsCredit: false, NativeAmt: 12345, RefID: 1}
			gLegsBuf[1] = PostingLeg{AccountID: acctCashUSD, Ccy: CcyUSD, IsCredit: true, NativeAmt: 12300, RefID: 1}
			gLedger.PostEntry(day, 999999, gLegsBuf[:2], rates)
		}
	}

	tb := gLedger.VerifyTrialBalance()
	if !tb.Balanced {
		return 0xDEAD0003
	}

	// Build simulated bank statement for acctCashUSD from GL + clearing delays + batching + fees + 2 in-transit items
	gRecon.ExtractCashGL(&gLedger, acctCashUSD)
	var batchKeys [64]uint32
	var batchSums [64]int64
	var batchDays [64]uint32
	numBatches := 0
	for i := 0; i < gRecon.numGL; i++ {
		it := gRecon.glItems[i]
		if it.RefID >= 50000 && it.RefID < 80000 {
			bk := it.RefID / 100
			slot := -1
			for b := 0; b < numBatches; b++ {
				if batchKeys[b] == bk {
					slot = b
					break
				}
			}
			if slot < 0 && numBatches < 64 {
				slot = numBatches
				batchKeys[slot] = bk
				batchSums[slot] = 0
				batchDays[slot] = 0
				numBatches++
			}
			if slot >= 0 {
				batchSums[slot] += it.Amount
				if it.Day > batchDays[slot] {
					batchDays[slot] = it.Day
				}
			}
			continue
		}
		// Leave last 2 items as uncleared in-transit checks
		if i >= gRecon.numGL-2 {
			continue
		}
		// Every 19th item has a 250-cent wire fee deducted by bank
		if i > 0 && i%19 == 0 && it.Amount > 500 {
			gRecon.AddBankLine(it.Day+1, it.Amount-250, it.RefID, 0)
		} else if i%11 == 0 {
			// Bank reassigned reference ID, clears 2 days later
			gRecon.AddBankLine(it.Day+2, it.Amount, 777000+uint32(i), 0)
		} else {
			gRecon.AddBankLine(it.Day+1, it.Amount, it.RefID, 0)
		}
	}
	for b := 0; b < numBatches; b++ {
		bk := batchKeys[b]
		gRecon.AddBankLine(batchDays[b]+1, batchSums[b], 950000+bk, bk)
	}
	// Add 1 unrecorded bank interest credit
	gRecon.AddBankLine(90, 4250, 990001, 0)

	recon := gRecon.Reconcile(500)
	if recon.ReconciledDiff != 0 {
		return 0xDEAD0004
	}

	h := uint64(14695981039346656037)
	h = fnv1a64(h, uint64(gLedger.NumEntry))
	h = fnv1a64(h, uint64(gLedger.NumLeg))
	h = fnv1a64(h, uint64(gLedger.Rejected))
	h = fnv1a64(h, uint64(gLedger.FxPlugCnt))
	h = fnv1a64(h, uint64(tb.TotalDebits))
	h = fnv1a64(h, uint64(tb.Assets))
	h = fnv1a64(h, uint64(tb.Revenue))
	h = fnv1a64(h, uint64(tb.Expenses))
	h = fnv1a64(h, uint64(gLedger.TailCRC))
	h = fnv1a64(h, gLedger.TailFNV)
	h = fnv1a64(h, uint64(recon.ExactMatched))
	h = fnv1a64(h, uint64(recon.BatchMatched))
	h = fnv1a64(h, uint64(recon.RefDateMatched))
	h = fnv1a64(h, uint64(recon.FeeAdjusted))
	h = fnv1a64(h, uint64(recon.UnmatchedGLCount))
	h = fnv1a64(h, uint64(recon.UnmatchedBankCnt))
	h = fnv1a64(h, uint64(recon.GLNetCash))
	h = fnv1a64(h, uint64(recon.BankNetCash))
	return h
}
