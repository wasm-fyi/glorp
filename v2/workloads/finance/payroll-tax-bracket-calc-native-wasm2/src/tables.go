package main

type FilingStatus uint8

const (
	StatusSingle FilingStatus = iota
	StatusMFJ
	StatusHoH
)

type StateCode uint8

const (
	StateCA StateCode = iota
	StateNY
	StateMA
	StateIL
	StateTX
	StateNJ
)

// Bracket represents a marginal tax bracket in cents and basis points (10000 = 100%, 100 = 1%).
type Bracket struct {
	FloorCents int64 // Annualized taxable income floor in cents
	RateBps    int64 // Marginal rate in bps (e.g. 2200 = 22.00%)
	BaseTax    int64 // Precomputed cumulative tax up to FloorCents
}

const (
	OasdiWageCapCents   int64 = 17_610_000 // $176,100.00
	OasdiRateBps        int64 = 620        // 6.20%
	MedicareRateBps     int64 = 145        // 1.45%
	AddlMedicareFloor   int64 = 20_000_000 // $200,000.00
	AddlMedicareRateBps int64 = 90         // 0.90%
	FutaWageCapCents    int64 = 700_000    // $7,000.00
	FutaRateBps         int64 = 60         // 0.60%

	Limit401kRegularCents int64 = 2_350_000 // $23,500.00
	Limit401kCatchupCents int64 = 750_000   // $7,500.00
	LimitHsaSelfCents     int64 = 430_000   // $4,300.00
	LimitHsaFamilyCents   int64 = 855_000   // $8,550.00
)

func federalStdDeduction(status FilingStatus) int64 {
	switch status {
	case StatusMFJ:
		return 3_000_000 // $30,000
	case StatusHoH:
		return 2_250_000 // $22,500
	default:
		return 1_500_000 // $15,000
	}
}

func compileBrackets(floors []int64, rates []int64, dst []Bracket) int {
	n := len(floors)
	var cum int64
	for i := 0; i < n; i++ {
		if i > 0 {
			span := floors[i] - floors[i-1]
			cum += (span * rates[i-1] + 5000) / 10000
		}
		dst[i] = Bracket{
			FloorCents: floors[i],
			RateBps:    rates[i],
			BaseTax:    cum,
		}
	}
	return n
}

var (
	fedSingle [7]Bracket
	fedMFJ    [7]Bracket
	fedHoH    [7]Bracket

	stateCA [9]Bracket
	stateNY [9]Bracket
	stateMA [2]Bracket
	stateIL [1]Bracket
	stateTX [1]Bracket
	stateNJ [7]Bracket
)

func initBracketTables() {
	fedRates := []int64{1000, 1200, 2200, 2400, 3200, 3500, 3700}

	compileBrackets(
		[]int64{0, 1_192_500, 4_847_500, 10_335_000, 19_730_000, 25_052_500, 62_635_000},
		fedRates,
		fedSingle[:],
	)
	compileBrackets(
		[]int64{0, 2_385_000, 9_695_000, 20_670_000, 39_460_000, 50_105_000, 75_160_000},
		fedRates,
		fedMFJ[:],
	)
	compileBrackets(
		[]int64{0, 1_700_000, 6_485_000, 10_335_000, 19_730_000, 25_050_000, 62_635_000},
		fedRates,
		fedHoH[:],
	)

	compileBrackets(
		[]int64{0, 1_075_600, 2_549_900, 4_024_500, 5_586_600, 7_060_600, 36_065_900, 43_278_700, 72_131_400},
		[]int64{100, 200, 400, 600, 800, 930, 1030, 1130, 1230},
		stateCA[:],
	)
	compileBrackets(
		[]int64{0, 850_000, 1_170_000, 1_390_000, 8_065_000, 21_540_000, 107_755_000, 500_000_000, 2_500_000_000},
		[]int64{400, 450, 525, 550, 600, 685, 965, 1030, 1090},
		stateNY[:],
	)
	compileBrackets(
		[]int64{0, 100_000_000},
		[]int64{500, 900},
		stateMA[:],
	)
	compileBrackets([]int64{0}, []int64{495}, stateIL[:])
	compileBrackets([]int64{0}, []int64{0}, stateTX[:])
	compileBrackets(
		[]int64{0, 2_000_000, 3_500_000, 4_000_000, 7_500_000, 50_000_000, 100_000_000},
		[]int64{140, 175, 350, 553, 637, 897, 1075},
		stateNJ[:],
	)
}

func evalProgressiveAnnual(taxableCents int64, table []Bracket) int64 {
	if taxableCents <= 0 || len(table) == 0 {
		return 0
	}
	// Binary search highest bracket whose FloorCents <= taxableCents
	lo, hi := 0, len(table)-1
	idx := 0
	for lo <= hi {
		mid := (lo + hi) >> 1
		if table[mid].FloorCents <= taxableCents {
			idx = mid
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	b := table[idx]
	excess := taxableCents - b.FloorCents
	return b.BaseTax + (excess*b.RateBps+5000)/10000
}
