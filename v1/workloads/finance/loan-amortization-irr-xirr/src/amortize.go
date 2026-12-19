package main

import "math"

type LoanSpec struct {
	Principal        float64
	AnnualRate       float64
	OriginationFeeBp float64
	ServicingFeeBp   float64
	ExtraPrincipal   float64
	StartDate        CivilDate
	TermMonths       int
	InterestOnlyMos  int
	BalloonAtMonth   int
	Conv             DayCountConv
}

type AmortRow struct {
	Period       int
	DateDays     int
	YearFrac     float64
	Payment      float64
	Principal    float64
	Interest     float64
	ExtraCurtail float64
	EndBalance   float64
}

type AmortSummary struct {
	RowsCount       int
	TotalInterest   float64
	TotalPrincipal  float64
	TotalPayments   float64
	LevelPayment    float64
	WeightedAvgLife float64
}

func computeLevelPayment(principal, periodicRate float64, nPeriods int) float64 {
	if nPeriods <= 0 {
		return principal
	}
	if periodicRate < 1e-12 {
		return principal / float64(nPeriods)
	}
	factor := math.Pow(1.0+periodicRate, float64(nPeriods))
	return principal * (periodicRate * factor) / (factor - 1.0)
}

// BuildAmortSchedule generates an exact period-by-period schedule into preallocated
// `rows` and emits irregular dated cash flows into `flows` (with net disbursement at t=0).
func BuildAmortSchedule(
	spec LoanSpec,
	rows []AmortRow,
	flows []CashFlow,
) (AmortSummary, int) {
	var sum AmortSummary
	totalMonths := spec.TermMonths
	if spec.BalloonAtMonth > 0 && spec.BalloonAtMonth < totalMonths {
		totalMonths = spec.BalloonAtMonth
	}

	amortPeriods := spec.TermMonths - spec.InterestOnlyMos
	if amortPeriods < 1 {
		amortPeriods = 1
	}
	monthlyNominal := spec.AnnualRate / 12.0
	levelPmt := computeLevelPayment(spec.Principal, monthlyNominal, amortPeriods)
	sum.LevelPayment = levelPmt

	// T=0 lender outflow net of origination fee points
	origFee := spec.Principal * (spec.OriginationFeeBp / 10000.0)
	t0Days := DaysFromCivil(spec.StartDate)
	flowIdx := 0
	flows[flowIdx] = CashFlow{
		Days:   t0Days,
		Amount: -(spec.Principal - origFee),
	}
	flowIdx++

	bal := spec.Principal
	prevDate := spec.StartDate
	walNum := 0.0

	for p := 1; p <= totalMonths && bal > 1e-8; p++ {
		curDate := AddMonths(spec.StartDate, p)
		yf := YearFraction(prevDate, curDate, spec.Conv)
		curDays := DaysFromCivil(curDate)

		grossRate := spec.AnnualRate + (spec.ServicingFeeBp / 10000.0)
		interest := bal * grossRate * yf
		var schedPrin float64
		var pmt float64

		if p == totalMonths && spec.BalloonAtMonth > 0 {
			schedPrin = bal
			pmt = interest + schedPrin
		} else if p <= spec.InterestOnlyMos {
			schedPrin = 0.0
			pmt = interest
		} else {
			pmt = levelPmt
			if pmt < interest {
				pmt = interest
			}
			schedPrin = pmt - interest
			if schedPrin > bal || p == totalMonths {
				schedPrin = bal
				pmt = interest + schedPrin
			}
		}

		extra := 0.0
		if p > spec.InterestOnlyMos && p < totalMonths && spec.ExtraPrincipal > 0.0 {
			remAfterSched := bal - schedPrin
			if remAfterSched > 0.0 {
				extra = spec.ExtraPrincipal
				if extra > remAfterSched {
					extra = remAfterSched
				}
			}
		}

		totalPrin := schedPrin + extra
		bal -= totalPrin
		if bal < 1e-9 {
			bal = 0.0
		}

		rows[sum.RowsCount] = AmortRow{
			Period:       p,
			DateDays:     curDays,
			YearFrac:     yf,
			Payment:      pmt + extra,
			Principal:    schedPrin,
			Interest:     interest,
			ExtraCurtail: extra,
			EndBalance:   bal,
		}
		sum.RowsCount++

		flows[flowIdx] = CashFlow{
			Days:   curDays,
			Amount: pmt + extra,
		}
		flowIdx++

		tYears := float64(curDays-t0Days) / 365.0
		walNum += totalPrin * tYears
		sum.TotalInterest += interest
		sum.TotalPrincipal += totalPrin
		sum.TotalPayments += pmt + extra

		prevDate = curDate
	}

	if sum.TotalPrincipal > 0.0 {
		sum.WeightedAvgLife = walNum / sum.TotalPrincipal
	}
	return sum, flowIdx
}
