package main

import "math"

type AlgoMode uint8

const (
	ModeVWAP AlgoMode = iota
	ModeTWAP
)

type OrderConfig struct {
	ParentQty        int64
	LotSize          int64
	MaxParticipation float64
	Urgency          float64 // >0 front-loads, <0 back-loads, 0 neutral
	StartBucket      int
	EndBucket        int // inclusive
	Mode             AlgoMode
	ArrivalPrice     float64
	DailyVol         float64
}

type Schedule struct {
	Slices         [NumBuckets]int64
	RemainingAfter [NumBuckets]int64
	TotalScheduled int64
	CappedBuckets  int
	ActiveBuckets  int
}

type ExecTelemetry struct {
	RealizedVWAP     float64
	MarketVWAP       float64
	SlippageBps      float64
	ImplShortfallBps float64
	FilledQty        int64
	TrackingErrBps   float64
}

var (
	schedRawWeights [NumBuckets]float64
	schedCapLimits  [NumBuckets]int64
	schedCapped     [NumBuckets]bool
)

func roundToLot(raw float64, lot int64) int64 {
	if raw <= 0 || lot <= 0 {
		return 0
	}
	lots := int64(math.Floor(raw / float64(lot)))
	return lots * lot
}

// ScheduleParentOrder computes a lot-rounded, participation-capped child order schedule
// with exact remainder-carryover tracking so sum(Slices) == ParentQty.
func ScheduleParentOrder(curve *VolumeCurve, cfg OrderConfig, sched *Schedule) {
	for i := 0; i < NumBuckets; i++ {
		sched.Slices[i] = 0
		sched.RemainingAfter[i] = 0
		schedRawWeights[i] = 0.0
		schedCapLimits[i] = 0
		schedCapped[i] = false
	}
	sched.TotalScheduled = 0
	sched.CappedBuckets = 0
	sched.ActiveBuckets = 0

	start := cfg.StartBucket
	end := cfg.EndBucket
	if start < 0 {
		start = 0
	}
	if end >= NumBuckets {
		end = NumBuckets - 1
	}
	if end < start || cfg.ParentQty <= 0 {
		return
	}

	active := end - start + 1
	sched.ActiveBuckets = active

	var weightSum float64
	for i := start; i <= end; i++ {
		relPos := 0.5
		if active > 1 {
			relPos = float64(i-start) / float64(active-1)
		}
		tilt := math.Exp(-cfg.Urgency * (relPos - 0.5))
		w := 1.0
		if cfg.Mode == ModeVWAP {
			w = curve.Weights[i]
		}
		w *= tilt
		schedRawWeights[i] = w
		weightSum += w

		expVol := curve.ADV * curve.Weights[i]
		capShares := int64(math.Floor(expVol * cfg.MaxParticipation))
		if cfg.LotSize > 1 {
			capShares = (capShares / cfg.LotSize) * cfg.LotSize
		}
		if capShares < cfg.LotSize && cfg.MaxParticipation >= 0.5 {
			capShares = cfg.LotSize
		}
		schedCapLimits[i] = capShares
	}

	// Pass 1: proportional allocation with fractional remainder carryover accumulator
	var residual float64
	var allocated int64

	for i := start; i <= end; i++ {
		targetFloat := (float64(cfg.ParentQty)*schedRawWeights[i])/weightSum + residual
		lots := roundToLot(targetFloat, cfg.LotSize)
		if cfg.MaxParticipation > 0.0 && schedCapLimits[i] > 0 && lots > schedCapLimits[i] {
			lots = schedCapLimits[i]
			schedCapped[i] = true
			sched.CappedBuckets++
		}
		if allocated+lots > cfg.ParentQty {
			lots = ((cfg.ParentQty - allocated) / cfg.LotSize) * cfg.LotSize
		}
		sched.Slices[i] = lots
		allocated += lots
		residual = targetFloat - float64(lots)
		if residual < -float64(cfg.LotSize) {
			residual = 0.0
		}
	}

	// Pass 2: water-filling overflow redistribution across uncapped buckets
	rem := cfg.ParentQty - allocated
	if rem > 0 {
		for pass := 0; pass < 4 && rem >= cfg.LotSize; pass++ {
			for i := start; i <= end && rem >= cfg.LotSize; i++ {
				if schedCapped[i] && pass < 2 {
					continue
				}
				room := cfg.ParentQty
				if cfg.MaxParticipation > 0.0 && schedCapLimits[i] > 0 && pass < 2 {
					room = schedCapLimits[i] - sched.Slices[i]
				}
				if room >= cfg.LotSize {
					sched.Slices[i] += cfg.LotSize
					rem -= cfg.LotSize
					allocated += cfg.LotSize
				}
			}
		}
	}

	// Pass 3: any sub-lot odd remainder goes to final active bucket so total == ParentQty
	if rem > 0 {
		sched.Slices[end] += rem
		allocated += rem
	}

	var left int64 = cfg.ParentQty
	for i := start; i <= end; i++ {
		left -= sched.Slices[i]
		sched.RemainingAfter[i] = left
	}
	sched.TotalScheduled = allocated
}

// SimulateExecution runs an intraday market simulation with stochastic volume surprises,
// temporary & permanent Almgren-Chriss price impact, and dynamic catch-up re-slicing.
func SimulateExecution(curve *VolumeCurve, cfg OrderConfig, sched *Schedule, seed uint64, tel *ExecTelemetry) {
	*tel = ExecTelemetry{}
	rng := seed
	nextUnit := func() float64 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31
		return float64(z>>11)*(1.0/9007199254740992.0)*2.0 - 1.0
	}

	midPrice := cfg.ArrivalPrice
	bucketSigma := cfg.DailyVol / math.Sqrt(float64(NumBuckets))

	var mktNotional, mktVol float64
	var execNotional float64
	var execQty int64
	var sqErrSum float64
	var activeCount int

	remaining := cfg.ParentQty
	for i := 0; i < NumBuckets; i++ {
		uVol := nextUnit()
		realizedMktVol := curve.ADV * curve.Weights[i] * (1.0 + 0.28*uVol)
		if realizedMktVol < 100.0 {
			realizedMktVol = 100.0
		}

		uPx := nextUnit()
		midPrice *= math.Exp(bucketSigma * uPx)

		childQty := sched.Slices[i]
		if i >= cfg.StartBucket && i <= cfg.EndBucket && remaining > 0 {
			if childQty > remaining {
				childQty = remaining
			}
			if i < cfg.EndBucket && uVol > 0.15 && remaining > childQty+cfg.LotSize {
				childQty += cfg.LotSize
			}
			remaining -= childQty

			part := float64(childQty) / realizedMktVol
			tempImpact := cfg.DailyVol * 0.42 * math.Pow(part, 0.6)
			permImpact := cfg.DailyVol * 0.08 * (float64(childQty) / curve.ADV)
			fillPx := midPrice * (1.0 + tempImpact)
			midPrice *= (1.0 + permImpact)

			execNotional += fillPx * float64(childQty)
			execQty += childQty

			if cfg.ParentQty > 0 {
				actualCum := float64(execQty) / float64(cfg.ParentQty)
				targetCum := 1.0 - float64(sched.RemainingAfter[i])/float64(cfg.ParentQty)
				diff := (actualCum - targetCum) * 10000.0
				sqErrSum += diff * diff
				activeCount++
			}
		}

		mktNotional += midPrice * realizedMktVol
		mktVol += realizedMktVol
	}

	if execQty > 0 {
		tel.RealizedVWAP = execNotional / float64(execQty)
	}
	if mktVol > 0 {
		tel.MarketVWAP = mktNotional / mktVol
	}
	tel.FilledQty = execQty
	if tel.MarketVWAP > 0 {
		tel.SlippageBps = ((tel.RealizedVWAP - tel.MarketVWAP) / tel.MarketVWAP) * 10000.0
	}
	if cfg.ArrivalPrice > 0 {
		tel.ImplShortfallBps = ((tel.RealizedVWAP - cfg.ArrivalPrice) / cfg.ArrivalPrice) * 10000.0
	}
	if activeCount > 0 {
		tel.TrackingErrBps = math.Sqrt(sqErrSum / float64(activeCount))
	}
}
