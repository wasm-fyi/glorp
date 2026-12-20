package main

import (
	"math"
	"sort"
)

const NumBuckets = 78 // 390-minute regular trading session in 5-minute buckets

type VolumeCurve struct {
	Weights   [NumBuckets]float64
	CumWeight [NumBuckets]float64
	Sorted    [NumBuckets]float64
	ADV       float64
	Top8Share float64
}

// InitIntradayUCurve synthesizes a realistic U-shaped historical intraday volume curve
// with morning auction decay, midday lunch trough, and closing auction surge.
func InitIntradayUCurve(c *VolumeCurve, adv float64, openWeight, closeWeight, lunchDepth float64) {
	c.ADV = adv

	var total float64
	for i := 0; i < NumBuckets; i++ {
		tau := float64(i) / float64(NumBuckets-1) // [0, 1] across 09:30 -> 16:00
		openBurst := openWeight * math.Exp(-tau/0.11)
		closeBurst := closeWeight * math.Exp(-(1.0-tau)/0.09)
		lunchDip := lunchDepth * math.Exp(-math.Pow((tau-0.46)/0.14, 2.0))
		base := 0.55 + 0.12*math.Cos(2.0*math.Pi*tau)
		w := base + openBurst + closeBurst - lunchDip
		if w < 0.12 {
			w = 0.12
		}
		c.Weights[i] = w
		total += w
	}

	invTotal := 1.0 / total
	cum := 0.0
	for i := 0; i < NumBuckets; i++ {
		w := c.Weights[i] * invTotal
		c.Weights[i] = w
		c.Sorted[i] = w
		cum += w
		c.CumWeight[i] = cum
	}
	c.CumWeight[NumBuckets-1] = 1.0

	sort.Float64s(c.Sorted[:])
	top8 := 0.0
	for i := NumBuckets - 8; i < NumBuckets; i++ {
		top8 += c.Sorted[i]
	}
	c.Top8Share = top8
}
