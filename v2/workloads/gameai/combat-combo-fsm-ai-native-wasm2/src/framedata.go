package main

type MoveID uint8

const (
	Move5LP MoveID = iota
	Move2LP
	Move5LK
	Move2MK
	Move5MP
	Move5HP
	Move2HP_AA
	Move6HK
	MoveThrow
	MoveFireball
	MoveDPLight
	MoveDPHeavy
	MoveTatsu
	MoveSuperLv1
	MoveSuperLv3
	MoveCount
)

type HitHeight uint8

const (
	HeightHigh HitHeight = iota
	HeightMid
	HeightLow
	HeightOverhead
	HeightThrow
)

const (
	CancelChain   uint8 = 1 << 0
	CancelSpecial uint8 = 1 << 1
	CancelSuper   uint8 = 1 << 2
	PropAirInvuln uint8 = 1 << 3
	PropFullInvuln uint8 = 1 << 4
	PropKnockdown uint8 = 1 << 5
)

type MoveData struct {
	ID         MoveID
	Startup    int
	Active     int
	Recovery   int
	OnHit      int
	OnBlock    int
	Damage     int
	Reach      int // in pixels
	Pushback   int
	Height     HitHeight
	MeterCost  int
	MeterGain  int
	CancelMask uint8
	Props      uint8
}

var moveTable = [MoveCount]MoveData{
	{Move5LP, 4, 3, 7, 5, 2, 300, 62, 14, HeightHigh, 0, 12, CancelChain | CancelSpecial, 0},
	{Move2LP, 4, 3, 8, 4, 1, 300, 64, 12, HeightHigh, 0, 12, CancelChain | CancelSpecial, 0},
	{Move5LK, 5, 3, 10, 4, -1, 350, 78, 16, HeightLow, 0, 14, CancelSpecial, 0},
	{Move2MK, 7, 3, 17, 3, -4, 650, 118, 26, HeightLow, 0, 22, CancelSpecial | CancelSuper, 0},
	{Move5MP, 6, 4, 12, 7, 2, 650, 88, 20, HeightMid, 0, 22, CancelSpecial | CancelSuper, 0},
	{Move5HP, 9, 4, 18, 5, -3, 900, 108, 30, HeightMid, 0, 30, CancelSpecial | CancelSuper, 0},
	{Move2HP_AA, 8, 6, 20, 4, -8, 850, 84, 22, HeightMid, 0, 26, CancelSpecial, PropAirInvuln},
	{Move6HK, 16, 4, 18, 6, 1, 950, 120, 24, HeightOverhead, 0, 28, CancelSuper, 0},
	{MoveThrow, 5, 3, 23, 0, 0, 1200, 48, 80, HeightThrow, 0, 20, 0, PropKnockdown},
	{MoveFireball, 13, 4, 26, 2, -5, 650, 420, 28, HeightMid, 0, 18, CancelSuper, 0},
	{MoveDPLight, 5, 8, 26, 0, -24, 1050, 76, 40, HeightMid, 0, 24, CancelSuper, PropAirInvuln | PropKnockdown},
	{MoveDPHeavy, 7, 10, 34, 0, -32, 1400, 88, 55, HeightMid, 0, 30, CancelSuper, PropFullInvuln | PropKnockdown},
	{MoveTatsu, 10, 12, 22, 0, -14, 1150, 145, 50, HeightMid, 0, 28, CancelSuper, PropKnockdown},
	{MoveSuperLv1, 6, 10, 36, 0, -22, 2200, 190, 70, HeightMid, 100, 0, 0, PropFullInvuln | PropKnockdown},
	{MoveSuperLv3, 4, 14, 48, 0, -36, 4000, 160, 90, HeightMid, 300, 0, 0, PropFullInvuln | PropKnockdown},
}

type ComboRoute struct {
	Moves      [5]MoveID
	Len        int
	TotalDmg   int
	CornerCarry int
	Knockdown  bool
}

var comboScaling = [6]int{100, 90, 80, 70, 60, 50}

func canFollow(prev MoveData, next MoveData, distance int, isCounterHit bool, meter int) (ok bool, usedCancel bool) {
	if next.MeterCost > meter {
		return false, false
	}
	if next.ID == MoveThrow {
		return false, false
	}
	if distance > next.Reach {
		return false, false
	}
	// Super cancel from special or cancelable normal
	if next.ID == MoveSuperLv1 || next.ID == MoveSuperLv3 {
		if (prev.CancelMask&CancelSuper) != 0 || prev.ID == MoveDPLight || prev.ID == MoveDPHeavy || prev.ID == MoveTatsu || prev.ID == MoveFireball {
			return true, true
		}
		return false, false
	}
	// Special cancel from cancelable normal
	if next.ID == MoveFireball || next.ID == MoveDPLight || next.ID == MoveDPHeavy || next.ID == MoveTatsu {
		if (prev.CancelMask & CancelSpecial) != 0 {
			return true, true
		}
		return false, false
	}
	// Chain cancel between light normals
	if (prev.CancelMask&CancelChain) != 0 && (next.ID == Move5LP || next.ID == Move2LP || next.ID == Move5LK) {
		return true, true
	}
	// True link: advantage on hit >= next startup
	adv := prev.OnHit
	if isCounterHit {
		adv += 2
	}
	if (prev.Props&PropKnockdown) == 0 && adv >= next.Startup {
		return true, false
	}
	return false, false
}

func searchComboDFS(
	cur MoveData,
	depth int,
	dist int,
	meter int,
	dmgSoFar int,
	carrySoFar int,
	isCounter bool,
	path *[5]MoveID,
	best *ComboRoute,
) {
	scoreCur := dmgSoFar + carrySoFar/2
	if (cur.Props & PropKnockdown) != 0 {
		scoreCur += 180
	}
	scoreBest := best.TotalDmg + best.CornerCarry/2
	if best.Knockdown {
		scoreBest += 180
	}
	if scoreCur > scoreBest {
		best.Len = depth
		for i := 0; i < depth; i++ {
			best.Moves[i] = path[i]
		}
		best.TotalDmg = dmgSoFar
		best.CornerCarry = carrySoFar
		best.Knockdown = (cur.Props & PropKnockdown) != 0
	}

	if depth >= 5 || (cur.Props&PropKnockdown) != 0 {
		return
	}

	for id := MoveID(0); id < MoveCount; id++ {
		next := moveTable[id]
		ok, _ := canFollow(cur, next, dist, isCounter, meter)
		if !ok {
			continue
		}
		scale := comboScaling[depth]
		addDmg := (next.Damage * scale) / 100
		nextDist := dist + next.Pushback/2
		nextMeter := meter - next.MeterCost + next.MeterGain
		if nextMeter > 300 {
			nextMeter = 300
		}
		path[depth] = id
		searchComboDFS(next, depth+1, nextDist, nextMeter, dmgSoFar+addDmg, carrySoFar+next.Pushback, false, path, best)
	}
}

func findBestCombo(starter MoveID, startDist int, meter int, isCounter bool) ComboRoute {
	m := moveTable[starter]
	var path [5]MoveID
	path[0] = starter
	best := ComboRoute{
		Moves:       path,
		Len:         1,
		TotalDmg:    m.Damage,
		CornerCarry: m.Pushback,
		Knockdown:   (m.Props & PropKnockdown) != 0,
	}
	nextMeter := meter + m.MeterGain
	if nextMeter > 300 {
		nextMeter = 300
	}
	searchComboDFS(m, 1, startDist+m.Pushback/2, nextMeter, m.Damage, m.Pushback, isCounter, &path, &best)
	return best
}
