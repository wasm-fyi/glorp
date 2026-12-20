package main

import (
	"math"
)

type AIState uint8

const (
	StateNeutral AIState = iota
	StatePunish
	StateAntiAir
	StateFrameTrap
	StateOkizeme
	StateDefense
)

type HabitTracker struct {
	HighBlockEWMA float64
	LowBlockEWMA  float64
	ThrowTechEWMA float64
	JumpInEWMA    float64
	MashEWMA      float64
	WakeupDPEWMA  float64
	WhiffPokeEWMA float64
	Samples       int
}

func NewHabitTracker() HabitTracker {
	return HabitTracker{
		HighBlockEWMA: 0.45,
		LowBlockEWMA:  0.55,
		ThrowTechEWMA: 0.30,
		JumpInEWMA:    0.20,
		MashEWMA:      0.35,
		WakeupDPEWMA:  0.15,
		WhiffPokeEWMA: 0.25,
	}
}

func ewma(cur, obs float64) float64 {
	const alpha = 0.12
	return cur*(1.0-alpha) + obs*alpha
}

func (h *HabitTracker) Observe(highBlk, lowBlk, throwTech, jumpIn, mash, wakeupDP, whiffPoke float64) {
	h.HighBlockEWMA = ewma(h.HighBlockEWMA, highBlk)
	h.LowBlockEWMA = ewma(h.LowBlockEWMA, lowBlk)
	h.ThrowTechEWMA = ewma(h.ThrowTechEWMA, throwTech)
	h.JumpInEWMA = ewma(h.JumpInEWMA, jumpIn)
	h.MashEWMA = ewma(h.MashEWMA, mash)
	h.WakeupDPEWMA = ewma(h.WakeupDPEWMA, wakeupDP)
	h.WhiffPokeEWMA = ewma(h.WhiffPokeEWMA, whiffPoke)
	h.Samples++
}

type Situation struct {
	Distance       int
	Meter          int
	PlusFrames     int
	EnemyRecovery  int
	EnemyAirborne  bool
	EnemyKnockdown bool
	EnemyAttacking bool
	EnemyAttackLow bool
}

type CandidateAction struct {
	Move   MoveID
	State  AIState
	EV     float64
	Route  ComboRoute
}

var gCands [MoveCount]CandidateAction

func sortCandidates(n int) {
	for i := 1; i < n; i++ {
		key := gCands[i]
		j := i - 1
		for j >= 0 && gCands[j].EV < key.EV {
			gCands[j+1] = gCands[j]
			j--
		}
		gCands[j+1] = key
	}
}

type CombatAI struct {
	State  AIState
	Habits HabitTracker
	Meter  int
	Score  int
}

func NewCombatAI() CombatAI {
	return CombatAI{
		State:  StateNeutral,
		Habits: NewHabitTracker(),
		Meter:  100,
	}
}

func (ai *CombatAI) Decide(sit Situation) CandidateAction {
	n := 0

	// 1. Guaranteed Punish check when opponent is in recovery
	if sit.EnemyRecovery > 0 {
		for id := MoveID(0); id < MoveCount; id++ {
			m := moveTable[id]
			if m.MeterCost > sit.Meter || sit.Distance > m.Reach {
				continue
			}
			if m.Startup <= sit.EnemyRecovery {
				route := findBestCombo(id, sit.Distance, sit.Meter, true)
				ev := float64(route.TotalDmg) + float64(route.CornerCarry)*1.5
				if route.Knockdown {
					ev += 220.0
				}
				gCands[n] = CandidateAction{Move: id, State: StatePunish, EV: ev, Route: route}
				n++
			}
		}
		if n > 0 {
			sortCandidates(n)
			ai.State = StatePunish
			return gCands[0]
		}
	}

	// 2. Anti-Air intercept when enemy is airborne
	if sit.EnemyAirborne {
		aaMoves := [3]MoveID{MoveDPLight, Move2HP_AA, MoveDPHeavy}
		for _, id := range aaMoves {
			m := moveTable[id]
			if m.MeterCost <= sit.Meter && sit.Distance <= m.Reach+28 {
				route := findBestCombo(id, sit.Distance, sit.Meter, false)
				invBonus := 0.0
				if (m.Props & PropAirInvuln) != 0 {
					invBonus = 450.0
				} else if (m.Props & PropFullInvuln) != 0 {
					invBonus = 600.0
				}
				ev := float64(route.TotalDmg) + invBonus - float64(m.Startup)*18.0
				gCands[n] = CandidateAction{Move: id, State: StateAntiAir, EV: ev, Route: route}
				n++
			}
		}
		if n > 0 {
			sortCandidates(n)
			ai.State = StateAntiAir
			return gCands[0]
		}
	}

	// 3. Defense when enemy is actively swinging
	if sit.EnemyAttacking {
		if ai.Habits.MashEWMA > 0.48 && sit.Meter >= 100 && sit.Distance <= 160 {
			r := findBestCombo(MoveSuperLv1, sit.Distance, sit.Meter, true)
			ai.State = StateDefense
			return CandidateAction{Move: MoveSuperLv1, State: StateDefense, EV: float64(r.TotalDmg) * 0.65, Route: r}
		}
		if sit.Distance <= moveTable[Move2LP].Reach && sit.PlusFrames >= 0 {
			r := findBestCombo(Move2LP, sit.Distance, sit.Meter, true)
			ai.State = StateDefense
			return CandidateAction{Move: Move2LP, State: StateDefense, EV: float64(r.TotalDmg) * 0.55, Route: r}
		}
		ai.State = StateDefense
		return CandidateAction{Move: Move5LP, State: StateDefense, EV: 120.0, Route: ComboRoute{Len: 0}}
	}

	// 4. Okizeme / Frame-Trap / Neutral expected-value evaluation
	baseState := StateNeutral
	if sit.EnemyKnockdown {
		baseState = StateOkizeme
	} else if sit.PlusFrames >= 1 {
		baseState = StateFrameTrap
	}

	for id := MoveID(0); id < MoveCount; id++ {
		m := moveTable[id]
		if m.MeterCost > sit.Meter || sit.Distance > m.Reach {
			continue
		}
		// Avoid raw unsafe DPs in neutral unless reading heavy jump/mash
		if (id == MoveDPLight || id == MoveDPHeavy) && !sit.EnemyAirborne {
			continue
		}

		isTrap := sit.PlusFrames > 0 && (m.Startup-sit.PlusFrames) <= 4 && (m.Startup-sit.PlusFrames) >= 1
		route := findBestCombo(id, sit.Distance, sit.Meter, isTrap)

		var pHit float64
		switch m.Height {
		case HeightLow:
			pHit = math.Max(0.08, (1.0-ai.Habits.LowBlockEWMA)*0.75)
		case HeightOverhead:
			pHit = math.Max(0.08, (1.0-ai.Habits.HighBlockEWMA)*0.70)
		case HeightThrow:
			pHit = math.Max(0.10, (1.0-ai.Habits.ThrowTechEWMA)*0.85)
			if sit.EnemyKnockdown {
				pHit *= 1.15
			}
		default:
			pHit = 0.25 + 0.45*ai.Habits.WhiffPokeEWMA
		}

		if isTrap {
			pHit += 0.45 * ai.Habits.MashEWMA
		}
		if sit.EnemyKnockdown && ai.Habits.WakeupDPEWMA > 0.35 && m.Startup <= 6 {
			pHit *= 0.45
		}
		pHit = math.Min(0.92, pHit)

		risk := float64(maxInt(0, -m.OnBlock-3)) * 85.0
		if m.Height == HeightThrow {
			risk += ai.Habits.ThrowTechEWMA * 180.0
		}
		plusBonus := float64(m.OnBlock) * 35.0
		ev := pHit*float64(route.TotalDmg) + (1.0-pHit)*plusBonus - risk
		if baseState == StateFrameTrap && isTrap {
			ev += 240.0
		}

		gCands[n] = CandidateAction{Move: id, State: baseState, EV: ev, Route: route}
		n++
	}

	if n == 0 {
		ai.State = StateNeutral
		r := findBestCombo(MoveFireball, sit.Distance, sit.Meter, false)
		return CandidateAction{Move: MoveFireball, State: StateNeutral, EV: float64(r.TotalDmg) * 0.25, Route: r}
	}

	sortCandidates(n)
	ai.State = gCands[0].State
	return gCands[0]
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
