package main

import (
	"container/heap"
	"math"
	"sort"
)

const (
	NumVenues     = 8
	LevelsPerBook = 8
	MaxHeapItems  = NumVenues * LevelsPerBook
)

type VenueKind uint8

const (
	VenueLit VenueKind = iota
	VenueDark
)

type Side uint8

const (
	SideBuy Side = iota
	SideSell
)

type BookLevel struct {
	PriceTicks int64 // fixed-point 1e-4 USD (100 = $0.01)
	Qty        int64
}

type Venue struct {
	ID            int
	Kind          VenueKind
	TakerFeeBps   float64 // positive = fee paid, negative = rebate earned
	MakerFeeBps   float64 // negative = rebate earned
	LatencyAdvBps float64 // adverse selection / latency drift penalty
	DarkFillProb  float64 // [0, 1] expected midpoint fill rate for dark pools
	DarkMinQty    int64
	DarkEstDepth  int64
	LeakageBps    float64 // information leakage penalty per 10k shares
	Levels        [LevelsPerBook]BookLevel
	NumLevels     int
}

type ParentOrder struct {
	Side       Side
	TotalQty   int64
	LimitTicks int64
	ArrivalMid float64
	FeeTier    int // 0..3 VIP volume discount
	Urgency    float64
}

type ChildSlice struct {
	VenueID     int
	IsDark      bool
	Qty         int64
	LimitTicks  int64
	EffCostBps  float64
	ExpectedFee float64 // dollars (in 1e-4 ticks * shares scale)
}

type RoutePlan struct {
	Slices         [NumVenues * 2]ChildSlice
	NumSlices      int
	FilledQty      int64
	DarkQty        int64
	LitQty         int64
	EffVwapTicks   float64
	NetFeeDollars  float64
	ShortfallBps   float64
	ExpectedTotBps float64
}

type MarginalOffer struct {
	VenueID    int
	LevelIdx   int
	RawTicks   int64
	AvailQty   int64
	EffPrice   float64 // effective price in ticks (lower is better for Buy, negated for Sell)
	FeeDollars float64 // fee per share in dollars
}

// Fixed-backing min-heap for container/heap (zero unbounded leaking growth)
type OfferHeap []MarginalOffer

func (h OfferHeap) Len() int { return len(h) }
func (h OfferHeap) Less(i, j int) bool {
	if math.Abs(h[i].EffPrice-h[j].EffPrice) > 1.0e-9 {
		return h[i].EffPrice < h[j].EffPrice
	}
	if h[i].AvailQty != h[j].AvailQty {
		return h[i].AvailQty > h[j].AvailQty
	}
	return h[i].VenueID < h[j].VenueID
}
func (h OfferHeap) Swap(i, j int) { h[i], h[j] = h[j], h[i] }
func (h *OfferHeap) Push(x any)   { *h = append(*h, x.(MarginalOffer)) }
func (h *OfferHeap) Pop() any {
	old := *h
	n := len(old)
	item := old[n-1]
	*h = old[:n-1]
	return item
}

var gHeapBacking [MaxHeapItems]MarginalOffer
var gDarkOrder [NumVenues]int

func tierFeeDiscount(tier int) float64 {
	// VIP tiers reduce taker fee by 0, 15%, 30%, 45%
	switch tier {
	case 1:
		return 0.85
	case 2:
		return 0.70
	case 3:
		return 0.55
	default:
		return 1.0
	}
}

func sweepLitVenues(
	venues *[NumVenues]Venue,
	ord ParentOrder,
	needQty int64,
	outSlices *[NumVenues * 2]ChildSlice,
	sliceStart int,
) (filled int64, totCostTicks float64, totFeeDollars float64, numOut int) {
	if needQty <= 0 {
		return 0, 0, 0, 0
	}
	disc := tierFeeDiscount(ord.FeeTier)
	h := OfferHeap(gHeapBacking[:0])

	for v := 0; v < NumVenues; v++ {
		ven := &venues[v]
		if ven.Kind != VenueLit {
			continue
		}
		feeBps := ven.TakerFeeBps
		if feeBps > 0 {
			feeBps *= disc
		}
		for l := 0; l < ven.NumLevels; l++ {
			lvl := ven.Levels[l]
			if lvl.Qty <= 0 {
				continue
			}
			if ord.Side == SideBuy && lvl.PriceTicks > ord.LimitTicks {
				continue
			}
			if ord.Side == SideSell && lvl.PriceTicks < ord.LimitTicks {
				continue
			}
			px := float64(lvl.PriceTicks)
			feeTicks := px * (feeBps * 1.0e-4)
			latTicks := px * (ven.LatencyAdvBps * 1.0e-4) * ord.Urgency
			var eff float64
			if ord.Side == SideBuy {
				eff = px + feeTicks + latTicks
			} else {
				// Minimize -net_proceeds_per_share
				eff = -(px - feeTicks - latTicks)
			}
			heap.Push(&h, MarginalOffer{
				VenueID:    v,
				LevelIdx:   l,
				RawTicks:   lvl.PriceTicks,
				AvailQty:   lvl.Qty,
				EffPrice:   eff,
				FeeDollars: (feeTicks * 1.0e-4),
			})
		}
	}

	var venueQty [NumVenues]int64
	var venueCost [NumVenues]float64
	var venueFee [NumVenues]float64
	var venueWorstLim [NumVenues]int64

	rem := needQty
	for h.Len() > 0 && rem > 0 {
		top := heap.Pop(&h).(MarginalOffer)
		take := top.AvailQty
		if take > rem {
			take = rem
		}
		rem -= take
		filled += take
		var realEff float64
		if ord.Side == SideBuy {
			realEff = top.EffPrice
		} else {
			realEff = -top.EffPrice
		}
		totCostTicks += float64(take) * realEff
		totFeeDollars += float64(take) * top.FeeDollars

		vid := top.VenueID
		venueQty[vid] += take
		venueCost[vid] += float64(take) * realEff
		venueFee[vid] += float64(take) * top.FeeDollars
		if venueWorstLim[vid] == 0 {
			venueWorstLim[vid] = top.RawTicks
		} else if ord.Side == SideBuy && top.RawTicks > venueWorstLim[vid] {
			venueWorstLim[vid] = top.RawTicks
		} else if ord.Side == SideSell && top.RawTicks < venueWorstLim[vid] {
			venueWorstLim[vid] = top.RawTicks
		}
	}

	idx := sliceStart
	for v := 0; v < NumVenues; v++ {
		if venueQty[v] > 0 && idx < len(outSlices) {
			vwap := venueCost[v] / float64(venueQty[v])
			var bps float64
			if ord.Side == SideBuy {
				bps = (vwap - ord.ArrivalMid) / ord.ArrivalMid * 10000.0
			} else {
				bps = (ord.ArrivalMid - vwap) / ord.ArrivalMid * 10000.0
			}
			outSlices[idx] = ChildSlice{
				VenueID:     v,
				IsDark:      false,
				Qty:         venueQty[v],
				LimitTicks:  venueWorstLim[v],
				EffCostBps:  bps,
				ExpectedFee: venueFee[v],
			}
			idx++
			numOut++
		}
	}
	return filled, totCostTicks, totFeeDollars, numOut
}

func RouteSmartOrder(venues *[NumVenues]Venue, ord ParentOrder) RoutePlan {
	var bestPlan RoutePlan
	bestPlan.ExpectedTotBps = 1.0e12

	// Collect dark pool candidates sorted by expected midpoint advantage
	darkList := gDarkOrder[:0]
	for v := 0; v < NumVenues; v++ {
		if venues[v].Kind == VenueDark && venues[v].DarkEstDepth > 0 {
			darkList = append(darkList, v)
		}
	}
	sort.Slice(darkList, func(i, j int) bool {
		vi := &venues[darkList[i]]
		vj := &venues[darkList[j]]
		scoreI := vi.DarkFillProb * (5.0 - vi.TakerFeeBps - vi.LeakageBps)
		scoreJ := vj.DarkFillProb * (5.0 - vj.TakerFeeBps - vj.LeakageBps)
		if math.Abs(scoreI-scoreJ) > 1.0e-9 {
			return scoreI > scoreJ
		}
		return vi.ID < vj.ID
	})

	midTicks := int64(math.Round(ord.ArrivalMid))
	darkAllowed := (ord.Side == SideBuy && midTicks <= ord.LimitTicks) ||
		(ord.Side == SideSell && midTicks >= ord.LimitTicks)

	// Search dark allocation fractions: 0%, 20%, 40%, 60%, 80%, 100% of DarkEstDepth cap
	maxSteps := 6
	if !darkAllowed || len(darkList) == 0 {
		maxSteps = 1
	}

	disc := tierFeeDiscount(ord.FeeTier)

	for step := 0; step < maxSteps; step++ {
		var cand RoutePlan
		darkTarget := int64(0)
		if step > 0 {
			frac := float64(step) * 0.20
			darkTarget = int64(float64(ord.TotalQty) * frac)
		}

		darkAllocated := int64(0)
		darkExpCostTicks := 0.0
		darkExpFeeDollars := 0.0
		sliceIdx := 0

		for _, dv := range darkList {
			if darkAllocated >= darkTarget {
				break
			}
			ven := &venues[dv]
			remNeed := darkTarget - darkAllocated
			alloc := remNeed
			if alloc > ven.DarkEstDepth {
				alloc = ven.DarkEstDepth
			}
			if alloc < ven.DarkMinQty {
				continue
			}
			feeBps := ven.TakerFeeBps * disc
			leak := ven.LeakageBps * (float64(alloc) / 10000.0) * (0.5 + ord.Urgency)
			// Midpoint peg price adjusted for fee & leakage
			var darkEff float64
			if ord.Side == SideBuy {
				darkEff = ord.ArrivalMid * (1.0 + (feeBps+leak)*1.0e-4)
			} else {
				darkEff = ord.ArrivalMid * (1.0 - (feeBps+leak)*1.0e-4)
			}
			// Expected fill combines dark fill prob and worst-case lit fallback penalty (1.8 bps)
			pFill := ven.DarkFillProb * (1.0 - 0.15*float64(alloc)/float64(ven.DarkEstDepth+1))
			if pFill < 0.05 {
				pFill = 0.05
			}
			var expEff float64
			if ord.Side == SideBuy {
				fallback := ord.ArrivalMid * (1.0 + (2.2+leak)*1.0e-4)
				expEff = pFill*darkEff + (1.0-pFill)*fallback
			} else {
				fallback := ord.ArrivalMid * (1.0 - (2.2+leak)*1.0e-4)
				expEff = pFill*darkEff + (1.0-pFill)*fallback
			}

			feePerShare := ord.ArrivalMid * 1.0e-4 * (feeBps * 1.0e-4)
			cand.Slices[sliceIdx] = ChildSlice{
				VenueID:     dv,
				IsDark:      true,
				Qty:         alloc,
				LimitTicks:  midTicks,
				EffCostBps:  feeBps + leak,
				ExpectedFee: float64(alloc) * feePerShare * pFill,
			}
			sliceIdx++
			darkAllocated += alloc
			darkExpCostTicks += float64(alloc) * expEff
			darkExpFeeDollars += float64(alloc) * feePerShare * pFill
		}

		litNeed := ord.TotalQty - darkAllocated
		litFilled, litCostTicks, litFeeDollars, litSlices := sweepLitVenues(
			venues, ord, litNeed, &cand.Slices, sliceIdx,
		)
		cand.NumSlices = sliceIdx + litSlices
		cand.DarkQty = darkAllocated
		cand.LitQty = litFilled
		cand.FilledQty = darkAllocated + litFilled

		if cand.FilledQty == 0 {
			continue
		}

		totCost := darkExpCostTicks + litCostTicks
		vwap := totCost / float64(cand.FilledQty)
		var sfBps float64
		if ord.Side == SideBuy {
			sfBps = (vwap - ord.ArrivalMid) / ord.ArrivalMid * 10000.0
		} else {
			sfBps = (ord.ArrivalMid - vwap) / ord.ArrivalMid * 10000.0
		}
		// Penalize unfilled shares heavily in objective so full fill is preferred when within limit
		unfilledRatio := float64(ord.TotalQty-cand.FilledQty) / float64(ord.TotalQty)
		obj := sfBps + unfilledRatio*250.0

		cand.EffVwapTicks = vwap
		cand.NetFeeDollars = darkExpFeeDollars + litFeeDollars
		cand.ShortfallBps = sfBps
		cand.ExpectedTotBps = obj

		if cand.ExpectedTotBps < bestPlan.ExpectedTotBps {
			bestPlan = cand
		}
	}

	return bestPlan
}
