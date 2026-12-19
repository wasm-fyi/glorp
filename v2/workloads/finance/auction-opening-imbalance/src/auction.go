package main

import (
	"encoding/binary"
	"sort"
)

type OrderSide int8

const (
	SideBuy OrderSide = iota
	SideSell
)

type OrderKind int8

const (
	KindLimit OrderKind = iota
	KindMarket
	KindImbalanceOnly
)

type Order struct {
	ID        uint64
	PriceTick int32
	Qty       int64
	Seq       uint32
	Side      OrderSide
	Kind      OrderKind
}

type ClearingResult struct {
	ClearingPrice  int32
	MatchedVol     int64
	Imbalance      int64
	ImbalanceSide  int8
	IndicativeLow  int32
	IndicativeHigh int32
	NumFills       uint32
	FillChecksum   uint64
}

type TickLevel struct {
	Price  int32
	Buy    int64
	Sell   int64
	IOBuy  int64
	IOSell int64
}

func min64(a, b int64) int64 {
	if a < b {
		return a
	}
	return b
}

func abs64(x int64) int64 {
	if x < 0 {
		return -x
	}
	return x
}

func abs32(x int32) int32 {
	if x < 0 {
		return -x
	}
	return x
}

// SolveCallAuction solves the single equilibrium clearing price and allocates fills.
func SolveCallAuction(orders []Order, prevClose int32, collarBps int32) ClearingResult {
	var res ClearingResult
	res.ClearingPrice = prevClose

	if len(orders) == 0 {
		return res
	}

	collarDelta := int32((int64(prevClose) * int64(collarBps)) / 10000)
	if collarDelta < 1 {
		collarDelta = 1
	}
	minPrice := prevClose - collarDelta
	maxPrice := prevClose + collarDelta

	var mktBuy, mktSell int64
	ticks := make([]int32, 0, len(orders)+1)
	ticks = append(ticks, prevClose)

	for i := 0; i < len(orders); i++ {
		o := orders[i]
		if o.Qty <= 0 {
			continue
		}
		if o.Kind == KindMarket {
			if o.Side == SideBuy {
				mktBuy += o.Qty
			} else {
				mktSell += o.Qty
			}
		} else {
			ticks = append(ticks, o.PriceTick)
		}
	}

	// Sort and deduplicate ticks
	sort.Slice(ticks, func(i, j int) bool { return ticks[i] < ticks[j] })
	uniq := ticks[:0]
	for i := 0; i < len(ticks); i++ {
		if i == 0 || ticks[i] != ticks[i-1] {
			uniq = append(uniq, ticks[i])
		}
	}
	ticks = uniq

	levels := make([]TickLevel, len(ticks))
	for i, p := range ticks {
		levels[i].Price = p
	}

	findTick := func(p int32) int {
		return sort.Search(len(levels), func(i int) bool { return levels[i].Price >= p })
	}

	for i := 0; i < len(orders); i++ {
		o := orders[i]
		if o.Qty <= 0 || o.Kind == KindMarket {
			continue
		}
		idx := findTick(o.PriceTick)
		if o.Kind == KindLimit {
			if o.Side == SideBuy {
				levels[idx].Buy += o.Qty
			} else {
				levels[idx].Sell += o.Qty
			}
		} else {
			if o.Side == SideBuy {
				levels[idx].IOBuy += o.Qty
			} else {
				levels[idx].IOSell += o.Qty
			}
		}
	}

	n := len(levels)
	cumBid := make([]int64, n)
	cumAsk := make([]int64, n)
	cumIOBid := make([]int64, n)
	cumIOAsk := make([]int64, n)

	// Cumulative bids from highest tick downward
	var runBid, runIOBid int64
	runBid = mktBuy
	for i := n - 1; i >= 0; i-- {
		runBid += levels[i].Buy
		runIOBid += levels[i].IOBuy
		cumBid[i] = runBid
		cumIOBid[i] = runIOBid
	}

	// Cumulative asks from lowest tick upward
	var runAsk, runIOAsk int64
	runAsk = mktSell
	for i := 0; i < n; i++ {
		runAsk += levels[i].Sell
		runIOAsk += levels[i].IOSell
		cumAsk[i] = runAsk
		cumIOAsk[i] = runIOAsk
	}

	// Apply Imbalance-Only (IO) absorption: IO orders only offset opposite surplus
	effBid := make([]int64, n)
	effAsk := make([]int64, n)
	for i := 0; i < n; i++ {
		b := cumBid[i]
		a := cumAsk[i]
		if a > b && cumIOBid[i] > 0 {
			add := min64(a-b, cumIOBid[i])
			b += add
		} else if b > a && cumIOAsk[i] > 0 {
			add := min64(b-a, cumIOAsk[i])
			a += add
		}
		effBid[i] = b
		effAsk[i] = a
	}

	// Step 1: Maximum matched volume inside collar
	var bestMatch int64 = -1
	for i := 0; i < n; i++ {
		p := levels[i].Price
		if p < minPrice || p > maxPrice {
			continue
		}
		m := min64(effBid[i], effAsk[i])
		if m > bestMatch {
			bestMatch = m
		}
	}

	if bestMatch <= 0 {
		res.MatchedVol = 0
		res.ClearingPrice = prevClose
		res.IndicativeLow = prevClose
		res.IndicativeHigh = prevClose
		return res
	}

	// Step 2: Minimum absolute imbalance among ticks achieving bestMatch
	var minAbsImb int64 = 1<<62 - 1
	for i := 0; i < n; i++ {
		p := levels[i].Price
		if p < minPrice || p > maxPrice {
			continue
		}
		if min64(effBid[i], effAsk[i]) != bestMatch {
			continue
		}
		imb := abs64(effBid[i] - effAsk[i])
		if imb < minAbsImb {
			minAbsImb = imb
		}
	}

	// Step 3 & 4: Collect tied candidates, apply market-pressure direction & prevClose proximity
	bestIdx := -1
	lowPrice := int32(0x7fffffff)
	highPrice := int32(-0x7fffffff)
	var sumSignedImb int64
	candCount := 0

	for i := 0; i < n; i++ {
		p := levels[i].Price
		if p < minPrice || p > maxPrice {
			continue
		}
		if min64(effBid[i], effAsk[i]) != bestMatch {
			continue
		}
		if abs64(effBid[i]-effAsk[i]) != minAbsImb {
			continue
		}
		if p < lowPrice {
			lowPrice = p
		}
		if p > highPrice {
			highPrice = p
		}
		sumSignedImb += (effBid[i] - effAsk[i])
		candCount++
	}

	for i := 0; i < n; i++ {
		p := levels[i].Price
		if p < minPrice || p > maxPrice {
			continue
		}
		if min64(effBid[i], effAsk[i]) != bestMatch {
			continue
		}
		if abs64(effBid[i]-effAsk[i]) != minAbsImb {
			continue
		}
		if bestIdx == -1 {
			bestIdx = i
			continue
		}
		bestP := levels[bestIdx].Price
		if sumSignedImb > 0 {
			// Buy surplus -> highest clearing price
			if p > bestP {
				bestIdx = i
			}
		} else if sumSignedImb < 0 {
			// Sell surplus -> lowest clearing price
			if p < bestP {
				bestIdx = i
			}
		} else {
			// Balanced -> closest to prevClose
			dCur := abs32(p - prevClose)
			dBest := abs32(bestP - prevClose)
			if dCur < dBest || (dCur == dBest && p < bestP) {
				bestIdx = i
			}
		}
	}

	clearPrice := levels[bestIdx].Price
	imb := effBid[bestIdx] - effAsk[bestIdx]
	res.ClearingPrice = clearPrice
	res.MatchedVol = bestMatch
	res.Imbalance = imb
	if imb > 0 {
		res.ImbalanceSide = 1
	} else if imb < 0 {
		res.ImbalanceSide = -1
	}
	res.IndicativeLow = lowPrice
	res.IndicativeHigh = highPrice

	// Allocate fills in strict auction priority: Market -> Aggressive Limit -> At-touch Limit (FIFO Seq) -> IO
	res.NumFills, res.FillChecksum = allocateFills(orders, clearPrice, bestMatch)
	return res
}

func orderPriority(o Order, side OrderSide, clearPrice int32) (eligible bool, tier int, dist int32) {
	if o.Side != side || o.Qty <= 0 {
		return false, 0, 0
	}
	if o.Kind == KindMarket {
		return true, 0, 0
	}
	if o.Kind == KindLimit {
		if side == SideBuy {
			if o.PriceTick > clearPrice {
				return true, 1, -(o.PriceTick - clearPrice)
			}
			if o.PriceTick == clearPrice {
				return true, 2, 0
			}
			return false, 0, 0
		}
		if o.PriceTick < clearPrice {
			return true, 1, -(clearPrice - o.PriceTick)
		}
		if o.PriceTick == clearPrice {
			return true, 2, 0
		}
		return false, 0, 0
	}
	// ImbalanceOnly
	if (side == SideBuy && o.PriceTick >= clearPrice) || (side == SideSell && o.PriceTick <= clearPrice) {
		return true, 3, 0
	}
	return false, 0, 0
}

func allocateFills(orders []Order, clearPrice int32, matchedVol int64) (uint32, uint64) {
	type rankedOrder struct {
		idx  int
		tier int
		dist int32
		seq  uint32
	}

	fillSide := func(side OrderSide, target int64) (uint32, uint64, int64) {
		cands := make([]rankedOrder, 0, len(orders)/2+1)
		for i, o := range orders {
			ok, tier, dist := orderPriority(o, side, clearPrice)
			if ok {
				cands = append(cands, rankedOrder{idx: i, tier: tier, dist: dist, seq: o.Seq})
			}
		}
		sort.Slice(cands, func(a, b int) bool {
			if cands[a].tier != cands[b].tier {
				return cands[a].tier < cands[b].tier
			}
			if cands[a].dist != cands[b].dist {
				return cands[a].dist < cands[b].dist
			}
			return cands[a].seq < cands[b].seq
		})

		rem := target
		var fills uint32
		var chk uint64 = 14695981039346656037
		var buf [16]byte
		var totalFilled int64

		for _, c := range cands {
			if rem <= 0 {
				break
			}
			o := orders[c.idx]
			take := min64(rem, o.Qty)
			rem -= take
			totalFilled += take
			fills++
			binary.LittleEndian.PutUint64(buf[0:8], o.ID)
			binary.LittleEndian.PutUint64(buf[8:16], uint64(take))
			for _, b := range buf {
				chk = (chk ^ uint64(b)) * 1099511628211
			}
		}
		return fills, chk, totalFilled
	}

	bf, bc, bTot := fillSide(SideBuy, matchedVol)
	sf, sc, sTot := fillSide(SideSell, matchedVol)
	if bTot != matchedVol || sTot != matchedVol {
		return 0, 0xDEAD
	}
	return bf + sf, bc ^ (sc * 0x9e3779b97f4a7c15)
}
