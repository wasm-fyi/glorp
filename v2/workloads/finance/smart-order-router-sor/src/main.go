package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

type rng64 uint64

func (r *rng64) next() uint64 {
	*r += 0x9e3779b97f4a7c15
	z := uint64(*r)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func quantize(v, scale float64) uint64 {
	s := v * scale
	if s > 9.0e17 {
		s = 9.0e17
	}
	if s < -9.0e17 {
		s = -9.0e17
	}
	if s >= 0 {
		return uint64(int64(s + 0.5))
	}
	return uint64(int64(s - 0.5))
}

func verifyKAT() bool {
	var venues [NumVenues]Venue

	// 1. Fee-inversion test:
	// Venue 0 (Lit): Ask $100.00 (1,000,000 ticks), +30 bps taker fee -> $100.30 all-in
	// Venue 1 (Lit): Ask $100.01 (1,000,100 ticks), -20 bps taker rebate -> $99.81 all-in
	for i := 0; i < NumVenues; i++ {
		venues[i] = Venue{ID: i, Kind: VenueLit, TakerFeeBps: 50.0, NumLevels: 0}
	}
	venues[0].TakerFeeBps = 30.0
	venues[0].NumLevels = 1
	venues[0].Levels[0] = BookLevel{PriceTicks: 1_000_000, Qty: 1000}

	venues[1].TakerFeeBps = -20.0
	venues[1].NumLevels = 1
	venues[1].Levels[0] = BookLevel{PriceTicks: 1_000_100, Qty: 500}

	ord1 := ParentOrder{
		Side:       SideBuy,
		TotalQty:   400,
		LimitTicks: 1_005_000,
		ArrivalMid: 1_000_000.0,
		FeeTier:    0,
		Urgency:    0.0,
	}
	p1 := RouteSmartOrder(&venues, ord1)
	if p1.FilledQty != 400 || p1.NumSlices != 1 || p1.Slices[0].VenueID != 1 {
		return false
	}

	// 2. Depth sweep across Venue 1 (500) + Venue 0 (1000) for 1,200 shares
	ord2 := ord1
	ord2.TotalQty = 1200
	p2 := RouteSmartOrder(&venues, ord2)
	if p2.FilledQty != 1200 || p2.NumSlices != 2 {
		return false
	}

	// 3. Dark pool MinQty gate test:
	// Venue 2 is dark with MinQty = 500; order of 300 shares must NOT use dark pool
	venues[2] = Venue{
		ID:           2,
		Kind:         VenueDark,
		TakerFeeBps:  0.0,
		DarkFillProb: 0.90,
		DarkMinQty:   500,
		DarkEstDepth: 2000,
		LeakageBps:   0.2,
	}
	ord3 := ord1
	ord3.TotalQty = 300
	p3 := RouteSmartOrder(&venues, ord3)
	if p3.DarkQty != 0 || p3.LitQty != 300 {
		return false
	}

	// Order of 1,000 shares should route a meaningful dark allocation
	ord4 := ord1
	ord4.TotalQty = 1000
	p4 := RouteSmartOrder(&venues, ord4)
	if p4.FilledQty != 1000 || p4.DarkQty < 200 {
		return false
	}

	return true
}

func buildVenueMatrix(prng *rng64, midTicks int64, side Side) [NumVenues]Venue {
	var venues [NumVenues]Venue
	// 5 Lit venues: NASDAQ, NYSE, BZX, IEX, EDGX
	litFees := [5]float64{28.0, 26.0, 30.0, 9.0, -14.0}
	litLat := [5]float64{0.4, 0.5, 0.3, 1.8, 0.6}

	for v := 0; v < 5; v++ {
		venues[v] = Venue{
			ID:            v,
			Kind:          VenueLit,
			TakerFeeBps:   litFees[v],
			MakerFeeBps:   -18.0 + float64(v)*2.0,
			LatencyAdvBps: litLat[v],
			NumLevels:     LevelsPerBook,
		}
		halfSpread := int64(100 + int(prng.next()%4)*100)
		for l := 0; l < LevelsPerBook; l++ {
			r := prng.next()
			step := int64(l) * int64(100+int(r%3)*100)
			var px int64
			if side == SideBuy {
				px = midTicks + halfSpread + step
			} else {
				px = midTicks - halfSpread - step
				if px < 100 {
					px = 100
				}
			}
			qty := int64(200 + (r>>8)%24*100 + uint64(l)*150)
			venues[v].Levels[l] = BookLevel{PriceTicks: px, Qty: qty}
		}
	}

	// 3 Dark pools: SigmaX, Crossfinder, Liquidnet
	darkFill := [3]float64{0.62, 0.54, 0.78}
	darkMin := [3]int64{100, 200, 800}
	darkFee := [3]float64{1.5, 2.0, 4.0}
	darkLeak := [3]float64{0.8, 1.1, 0.3}

	for d := 0; d < 3; d++ {
		v := 5 + d
		r := prng.next()
		venues[v] = Venue{
			ID:           v,
			Kind:         VenueDark,
			TakerFeeBps:  darkFee[d],
			DarkFillProb: darkFill[d],
			DarkMinQty:   darkMin[d],
			DarkEstDepth: int64(1500 + (r%45)*200),
			LeakageBps:   darkLeak[d],
		}
	}
	return venues
}

//export benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	prng := rng64(0x534F525F524F5554)
	h := fnv.New64a()
	var buf [8]byte

	// Route 64 institutional parent orders across lit & dark venue depth matrices
	for i := 0; i < 64; i++ {
		r0 := prng.next()
		r1 := prng.next()

		side := SideBuy
		if (r0 & 1) == 1 {
			side = SideSell
		}
		midTicks := int64(250_000 + (r0%4500)*100) // $25 .. $475
		totalQty := int64(400 + ((r0 >> 16) % 85)*200)
		collar := int64(math.Round(float64(midTicks) * 0.015))
		limitTicks := midTicks + collar
		if side == SideSell {
			limitTicks = midTicks - collar
			if limitTicks < 100 {
				limitTicks = 100
			}
		}
		ord := ParentOrder{
			Side:       side,
			TotalQty:   totalQty,
			LimitTicks: limitTicks,
			ArrivalMid: float64(midTicks),
			FeeTier:    int((r1 >> 4) % 4),
			Urgency:    float64((r1>>8)%10) * 0.1,
		}

		venues := buildVenueMatrix(&prng, midTicks, side)
		plan := RouteSmartOrder(&venues, ord)

		binary.LittleEndian.PutUint64(buf[:], uint64(plan.FilledQty))
		_, _ = h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(plan.DarkQty))
		_, _ = h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(plan.LitQty))
		_, _ = h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], quantize(plan.EffVwapTicks, 100.0))
		_, _ = h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], quantize(plan.NetFeeDollars, 10000.0))
		_, _ = h.Write(buf[:])
		binary.LittleEndian.PutUint64(buf[:], quantize(plan.ShortfallBps, 1000.0))
		_, _ = h.Write(buf[:])

		for s := 0; s < plan.NumSlices; s++ {
			sl := plan.Slices[s]
			binary.LittleEndian.PutUint64(buf[:], uint64(sl.VenueID)<<32|uint64(sl.Qty))
			_, _ = h.Write(buf[:])
		}
	}

	return h.Sum64()
}

func main() {}
