package main

import (
	"math"
	"sort"
)

type CashFlow struct {
	Days   int
	Amount float64
}

type cashFlowSorter []CashFlow

func (s cashFlowSorter) Len() int           { return len(s) }
func (s cashFlowSorter) Less(i, j int) bool { return s[i].Days < s[j].Days }
func (s cashFlowSorter) Swap(i, j int)      { s[i], s[j] = s[j], s[i] }

func evalXnpvAndDeriv(flows []CashFlow, rate float64) (float64, float64) {
	if len(flows) == 0 || rate <= -0.999999 {
		return math.NaN(), 0.0
	}
	d0 := flows[0].Days
	base := 1.0 + rate
	npv := 0.0
	dnpv := 0.0
	for i := 0; i < len(flows); i++ {
		t := float64(flows[i].Days-d0) / 365.0
		cf := flows[i].Amount
		if t == 0.0 {
			npv += cf
			continue
		}
		df := math.Pow(base, -t)
		npv += cf * df
		dnpv -= t * cf * df / base
	}
	return npv, dnpv
}

// SolveXIRR finds the annualized internal rate of return for irregular dated cash flows
// using safeguarded Newton-Raphson with bracketed bisection fallback.
func SolveXIRR(flows []CashFlow, guess float64) (float64, float64, int, bool) {
	if len(flows) < 2 {
		return 0.0, 0.0, 0, false
	}
	sort.Sort(cashFlowSorter(flows))

	lo := -0.95
	hi := 4.0
	fLo, _ := evalXnpvAndDeriv(flows, lo)
	fHi, _ := evalXnpvAndDeriv(flows, hi)

	for expand := 0; expand < 8 && fLo*fHi > 0.0; expand++ {
		hi *= 2.0
		fHi, _ = evalXnpvAndDeriv(flows, hi)
	}
	if fLo*fHi > 0.0 {
		return 0.0, fLo, 0, false
	}

	// Ensure f(lo) and f(hi) track opposite signs cleanly
	x := guess
	if !(x > lo && x < hi) {
		x = 0.08
	}

	const tol = 1e-8
	iters := 0
	for iter := 1; iter <= 80; iter++ {
		iters = iter
		fx, dfx := evalXnpvAndDeriv(flows, x)
		if math.IsNaN(fx) {
			x = 0.5 * (lo + hi)
			continue
		}
		if math.Abs(fx) < tol || (hi-lo) < 1e-11 {
			return x, fx, iters, true
		}

		if (fx > 0.0) == (fLo > 0.0) {
			lo = x
			fLo = fx
		} else {
			hi = x
			fHi = fx
		}

		var nextX float64
		useBisect := true
		if math.Abs(dfx) > 1e-12 {
			cand := x - fx/dfx
			if cand > lo && cand < hi {
				nextX = cand
				useBisect = false
			}
		}
		if useBisect {
			nextX = 0.5 * (lo + hi)
		}
		if math.Abs(nextX-x) < 1e-11 {
			fxEnd, _ := evalXnpvAndDeriv(flows, nextX)
			return nextX, fxEnd, iters, true
		}
		x = nextX
	}

	fx, _ := evalXnpvAndDeriv(flows, x)
	return x, fx, iters, math.Abs(fx) < 1e-4
}
