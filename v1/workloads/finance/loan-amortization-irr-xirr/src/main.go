package main

import (
	"encoding/binary"
	"hash"
	"hash/fnv"
	"math"
)

const (
	maxAmortRows = 360
	maxCashFlows = 368
)

var (
	workRows  [maxAmortRows]AmortRow
	workFlows [maxCashFlows]CashFlow
	scratch8  [8]byte
	hasher    hash.Hash64 = fnv.New64a()
)

func mixU64(v uint64) {
	binary.LittleEndian.PutUint64(scratch8[:], v)
	_, _ = hasher.Write(scratch8[:])
}

func mixF64(x, scale float64) {
	if math.IsNaN(x) || math.IsInf(x, 0) {
		mixU64(0xdeadbeef0001)
		return
	}
	mixU64(uint64(int64(math.Round(x * scale))))
}

//export benchmark
func benchmark() uint64 {
	hasher.Reset()

	convs := [4]DayCountConv{ConvAct360, ConvAct365F, Conv30360US, ConvActActISDA}
	var rng uint64 = 0x4c4f414e5f584952

	const numLoans = 48
	for i := 0; i < numLoans; i++ {
		rng += 0x9e3779b97f4a7c15
		z := (rng ^ (rng >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31

		conv := convs[i&3]
		principal := 125000.0 + float64((z%40)*25000)
		annualRate := 0.0375 + float64((z>>8)%14)*0.005
		origFeeBp := float64(((z >> 16) % 5) * 50)
		servFeeBp := float64(((z >> 20) % 3) * 15)
		termMonths := 60
		switch i % 4 {
		case 0:
			termMonths = 360
		case 1:
			termMonths = 180
		case 2:
			termMonths = 120
		case 3:
			termMonths = 60
		}
		ioMonths := 0
		if (i % 5) == 0 {
			ioMonths = 12
		}
		balloon := 0
		if (i % 6) == 3 && termMonths >= 120 {
			balloon = 60
		}
		extra := 0.0
		if (i % 3) == 1 {
			extra = 350.0 + float64((z>>24)%8)*100.0
		}

		spec := LoanSpec{
			Principal:        principal,
			AnnualRate:       annualRate,
			OriginationFeeBp: origFeeBp,
			ServicingFeeBp:   servFeeBp,
			ExtraPrincipal:   extra,
			StartDate:        CivilDate{Year: 2024 + (i % 3), Month: 1 + (i % 12), Day: 15 + (i % 14)},
			TermMonths:       termMonths,
			InterestOnlyMos:  ioMonths,
			BalloonAtMonth:   balloon,
			Conv:             conv,
		}

		sum, flowCount := BuildAmortSchedule(spec, workRows[:], workFlows[:])
		xirr, residual, iters, ok := SolveXIRR(workFlows[:flowCount], annualRate)

		mixU64(uint64(sum.RowsCount))
		mixF64(sum.LevelPayment, 100.0)
		mixF64(sum.TotalInterest, 100.0)
		mixF64(sum.TotalPrincipal, 100.0)
		mixF64(sum.WeightedAvgLife, 1e6)
		mixF64(xirr, 1e8)
		mixF64(residual, 1e6)
		mixU64(uint64(iters))
		if ok {
			mixU64(1)
		} else {
			mixU64(0)
		}

		// Hash sample schedule checkpoints
		for r := 0; r < sum.RowsCount; r += 12 {
			mixF64(workRows[r].Interest, 100.0)
			mixF64(workRows[r].EndBalance, 100.0)
		}
	}

	// Part 2: Irregular construction drawdown & step-up repayment XIRR portfolio (32 deals)
	for j := 0; j < 32; j++ {
		rng += 0x9e3779b97f4a7c15
		z := (rng ^ (rng >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31

		baseDate := CivilDate{Year: 2025, Month: 1 + (j % 6), Day: 1 + (j % 20)}
		nFlows := 18
		totalOut := 0.0
		curDate := baseDate

		for k := 0; k < 4; k++ {
			amt := -(150000.0 + float64(((z>>uint(k*6))%15)*20000))
			totalOut += -amt
			workFlows[k] = CashFlow{Days: DaysFromCivil(curDate), Amount: amt}
			curDate = AddDays(curDate, 23+int((z>>uint(k*4))%45))
		}
		// Irregular milestone repayments + final exit payoff
		for k := 4; k < nFlows-1; k++ {
			amt := 22000.0 + float64(((z>>uint(k*2))%25)*3500)
			workFlows[k] = CashFlow{Days: DaysFromCivil(curDate), Amount: amt}
			curDate = AddDays(curDate, 31+int((z>>uint(k))%60))
		}
		workFlows[nFlows-1] = CashFlow{
			Days:   DaysFromCivil(AddDays(curDate, 45)),
			Amount: totalOut * (0.72 + 0.04*float64(j%6)),
		}

		// Permute order before passing to SolveXIRR to exercise chronological sorting
		workFlows[2], workFlows[7] = workFlows[7], workFlows[2]
		workFlows[5], workFlows[12] = workFlows[12], workFlows[5]

		xirr, residual, iters, ok := SolveXIRR(workFlows[:nFlows], 0.12)
		mixF64(xirr, 1e8)
		mixF64(residual, 1e6)
		mixU64(uint64(iters))
		if ok {
			mixU64(1)
		} else {
			mixU64(0)
		}
	}

	return hasher.Sum64()
}

func main() {}
