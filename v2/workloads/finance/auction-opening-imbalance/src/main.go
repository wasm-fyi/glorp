package main

type rng64 uint64

func (r *rng64) next() uint64 {
	*r += 0x9e3779b97f4a7c15
	z := uint64(*r)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func verifyKAT() bool {
	// 1. Unique max-volume clearing price
	orders1 := []Order{
		{ID: 1, PriceTick: 10020, Qty: 100, Seq: 1, Side: SideBuy, Kind: KindLimit},
		{ID: 2, PriceTick: 10010, Qty: 150, Seq: 2, Side: SideBuy, Kind: KindLimit},
		{ID: 3, PriceTick: 10000, Qty: 200, Seq: 3, Side: SideBuy, Kind: KindLimit},
		{ID: 4, PriceTick: 9990, Qty: 120, Seq: 4, Side: SideSell, Kind: KindLimit},
		{ID: 5, PriceTick: 10010, Qty: 130, Seq: 5, Side: SideSell, Kind: KindLimit},
		{ID: 6, PriceTick: 10020, Qty: 200, Seq: 6, Side: SideSell, Kind: KindLimit},
	}
	r1 := SolveCallAuction(orders1, 10005, 1000)
	// At 10010: Bid=250, Ask=250 -> Matched=250, Imbalance=0
	if r1.ClearingPrice != 10010 || r1.MatchedVol != 250 || r1.Imbalance != 0 || r1.FillChecksum == 0xDEAD {
		return false
	}

	// 2. Tied volume & imbalance broken by buy-pressure direction (Rule 3)
	orders2 := []Order{
		{ID: 10, PriceTick: 10050, Qty: 300, Seq: 1, Side: SideBuy, Kind: KindLimit},
		{ID: 11, PriceTick: 10000, Qty: 100, Seq: 2, Side: SideSell, Kind: KindLimit},
		{ID: 12, PriceTick: 10030, Qty: 100, Seq: 3, Side: SideSell, Kind: KindLimit},
	}
	// Ticks 10030..10050 all match 200 with buy surplus +100 -> highest price 10050 wins
	r2 := SolveCallAuction(orders2, 10010, 1000)
	if r2.ClearingPrice != 10050 || r2.MatchedVol != 200 || r2.Imbalance != 100 {
		return false
	}

	// 3. Tied balanced ticks broken by prevClose proximity (Rule 4)
	orders3 := []Order{
		{ID: 20, PriceTick: 10200, Qty: 100, Seq: 1, Side: SideBuy, Kind: KindLimit},
		{ID: 21, PriceTick: 10000, Qty: 100, Seq: 2, Side: SideSell, Kind: KindLimit},
	}
	// prevClose = 10050 lies inside [10000, 10200] -> exact 10050 wins
	r3 := SolveCallAuction(orders3, 10050, 1000)
	if r3.ClearingPrice != 10050 || r3.MatchedVol != 100 || r3.Imbalance != 0 {
		return false
	}

	// 4. Imbalance-Only sell order offsets buy surplus without creating sell imbalance
	orders4 := []Order{
		{ID: 30, PriceTick: 0, Qty: 200, Seq: 1, Side: SideBuy, Kind: KindMarket},
		{ID: 31, PriceTick: 10000, Qty: 120, Seq: 2, Side: SideSell, Kind: KindLimit},
		{ID: 32, PriceTick: 10000, Qty: 80, Seq: 3, Side: SideSell, Kind: KindImbalanceOnly},
	}
	r4 := SolveCallAuction(orders4, 10000, 1000)
	if r4.MatchedVol != 200 || r4.Imbalance != 0 || r4.FillChecksum == 0xDEAD {
		return false
	}

	return true
}

var gOrders [400]Order

//export benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	prng := rng64(0x6A09E667F3BCC909)
	h := uint64(14695981039346656037)

	for sec := 0; sec < 48; sec++ {
		prevClose := int32(2500 + (sec*317)%25000) // $25.00 to $275.00 in cents
		nOrders := 180 + int(prng.next()%200)
		skew := int32((sec % 5) - 2) * 18 // directional overnight news skew

		for i := 0; i < nOrders; i++ {
			r := prng.next()
			side := SideBuy
			if (r & 1) == 1 {
				side = SideSell
			}
			kind := KindLimit
			kindRoll := (r >> 1) % 20
			if kindRoll == 0 {
				kind = KindMarket
			} else if kindRoll == 1 {
				kind = KindImbalanceOnly
			}

			// Price centered around prevClose + skew with fat-tailed crossing
			spread := int32((prng.next() % 180)) - 90
			var price int32
			if side == SideBuy {
				price = prevClose + skew + 25 + spread
			} else {
				price = prevClose + skew - 25 + spread
			}
			if price < 100 {
				price = 100
			}
			qty := int64(10 + (prng.next()%50)*10)
			if kind == KindMarket {
				price = 0
			}

			gOrders[i] = Order{
				ID:        uint64(sec*1000 + i + 1),
				PriceTick: price,
				Qty:       qty,
				Seq:       uint32(i + 1),
				Side:      side,
				Kind:      kind,
			}
		}

		res := SolveCallAuction(gOrders[:nOrders], prevClose, 1000)
		if res.FillChecksum == 0xDEAD {
			return 0xDEAD0002
		}
		h = fnv64(h, uint64(uint32(res.ClearingPrice)))
		h = fnv64(h, uint64(res.MatchedVol))
		h = fnv64(h, uint64(res.Imbalance))
		h = fnv64(h, uint64(res.ImbalanceSide+2))
		h = fnv64(h, uint64(uint32(res.IndicativeLow)))
		h = fnv64(h, uint64(uint32(res.IndicativeHigh)))
		h = fnv64(h, uint64(res.NumFills))
		h = fnv64(h, res.FillChecksum)
	}

	return h
}

func main() {}
