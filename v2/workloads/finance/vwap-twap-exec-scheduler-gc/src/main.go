package main

import (
	"encoding/binary"
	"hash"
	"hash/fnv"
	"math"
)

var (
	gLargeCapCurve VolumeCurve
	gMidCapCurve   VolumeCurve
	gSched         Schedule
	gTel           ExecTelemetry
	gHashBuf       [8]byte
)

func quantizeF64(x, scale float64) uint64 {
	v := x * scale
	if v > 1e15 {
		v = 1e15
	} else if v < -1e15 {
		v = -1e15
	}
	if v >= 0 {
		return uint64(int64(v + 0.5))
	}
	return uint64(int64(v - 0.5))
}

func hashU64(h hash.Hash64, v uint64) {
	binary.LittleEndian.PutUint64(gHashBuf[:], v)
	_, _ = h.Write(gHashBuf[:])
}

func verifyInvariants(curve *VolumeCurve) bool {
	if curve.Weights[0] <= curve.Weights[36] || curve.Weights[NumBuckets-1] <= curve.Weights[36] {
		return false
	}

	cfgVwap := OrderConfig{
		ParentQty:        125000,
		LotSize:          100,
		MaxParticipation: 0.25,
		Urgency:          0.0,
		StartBucket:      0,
		EndBucket:        NumBuckets - 1,
		Mode:             ModeVWAP,
		ArrivalPrice:     100.0,
		DailyVol:         0.018,
	}
	ScheduleParentOrder(curve, cfgVwap, &gSched)
	if gSched.TotalScheduled != cfgVwap.ParentQty {
		return false
	}
	var sumVwap int64
	for i := 0; i < NumBuckets; i++ {
		if gSched.Slices[i]%100 != 0 {
			return false
		}
		sumVwap += gSched.Slices[i]
	}
	if sumVwap != cfgVwap.ParentQty {
		return false
	}

	cfgTwap := OrderConfig{
		ParentQty:        77735,
		LotSize:          50,
		MaxParticipation: 0.5,
		Urgency:          0.0,
		StartBucket:      12,
		EndBucket:        65,
		Mode:             ModeTWAP,
		ArrivalPrice:     100.0,
		DailyVol:         0.018,
	}
	ScheduleParentOrder(curve, cfgTwap, &gSched)
	if gSched.TotalScheduled != cfgTwap.ParentQty {
		return false
	}
	var sumTwap int64
	for i := 0; i < NumBuckets; i++ {
		sumTwap += gSched.Slices[i]
	}
	if sumTwap != cfgTwap.ParentQty {
		return false
	}

	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	InitIntradayUCurve(&gLargeCapCurve, 8500000.0, 2.4, 3.1, 0.32)
	InitIntradayUCurve(&gMidCapCurve, 1200000.0, 1.9, 2.7, 0.25)

	if !verifyInvariants(&gLargeCapCurve) {
		return 0xDEAD000300000001
	}

	orders := [6]OrderConfig{
		{250000, 100, 0.14, 0.0, 0, 77, ModeVWAP, 184.50, 0.016},
		{250000, 100, 0.18, 0.4, 0, 77, ModeVWAP, 184.50, 0.016},
		{180000, 100, 0.20, 0.0, 6, 71, ModeTWAP, 184.50, 0.016},
		{85430, 50, 0.15, -0.35, 20, 77, ModeVWAP, 64.20, 0.029},
		{64000, 100, 0.22, 0.25, 0, 38, ModeTWAP, 64.20, 0.029},
		{412750, 100, 0.12, 0.65, 0, 77, ModeVWAP, 312.80, 0.021},
	}

	h := fnv.New64a()
	hashU64(h, quantizeF64(gLargeCapCurve.Top8Share, 1e9))
	hashU64(h, quantizeF64(gMidCapCurve.Top8Share, 1e9))

	for idx, cfg := range orders {
		curve := &gLargeCapCurve
		if idx == 3 || idx == 4 {
			curve = &gMidCapCurve
		}
		ScheduleParentOrder(curve, cfg, &gSched)
		for b := 0; b < NumBuckets; b++ {
			hashU64(h, uint64(gSched.Slices[b]))
		}
		hashU64(h, uint64(gSched.CappedBuckets))

		seed := uint64(0x9e3779b97f4a7c15) ^ uint64(idx+1)*0xbf58476d1ce4e5b9
		SimulateExecution(curve, cfg, &gSched, seed, &gTel)
		if gTel.FilledQty != cfg.ParentQty || math.IsNaN(gTel.RealizedVWAP) {
			return 0xDEAD000300000002
		}
		hashU64(h, uint64(gTel.FilledQty))
		hashU64(h, quantizeF64(gTel.RealizedVWAP, 1e6))
		hashU64(h, quantizeF64(gTel.MarketVWAP, 1e6))
		hashU64(h, quantizeF64(gTel.SlippageBps, 1e4))
		hashU64(h, quantizeF64(gTel.ImplShortfallBps, 1e4))
		hashU64(h, quantizeF64(gTel.TrackingErrBps, 1e4))
	}

	return h.Sum64()
}

func main() {}
