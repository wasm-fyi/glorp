package main

import "math"

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func verifyFrameDataAndCombos() bool {
	// 1. 5MP (+7 on hit) must link into 5LP (4f startup) or cancel into 5MP->DP/Tatsu
	r := findBestCombo(Move5MP, 55, 100, false)
	if r.Len < 2 || r.TotalDmg <= moveTable[Move5MP].Damage {
		return false
	}

	// 2. Punishing a -8 move at close range must pick a <= 8f punish starter
	ai := NewCombatAI()
	act := ai.Decide(Situation{
		Distance:      60,
		Meter:         100,
		EnemyRecovery: 8,
	})
	if act.State != StatePunish || moveTable[act.Move].Startup > 8 {
		return false
	}

	// 3. Airborne jump-in must select an AntiAir move
	actAA := ai.Decide(Situation{
		Distance:      70,
		Meter:         0,
		EnemyAirborne: true,
	})
	if actAA.State != StateAntiAir {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyFrameDataAndCombos() {
		return 0xDEAD0001
	}

	h := uint64(0x9e3779b97f4a7c15)

	// 4 opponent archetypes simulated over 250 rounds each (1000 total decisions)
	for arch := 0; arch < 4; arch++ {
		ai := NewCombatAI()
		meter := 100
		rng := uint64(0x123456789abcdef0) ^ uint64(arch+1)*0x9e3779b97f4a7c15

		for round := 0; round < 250; round++ {
			rng ^= rng << 13
			rng ^= rng >> 7
			rng ^= rng << 17

			// Update opponent habit telemetry per archetype
			switch arch {
			case 0: // Rushdown masher: mashes on minus frames, low-blocks often
				ai.Habits.Observe(0.25, 0.70, 0.45, 0.25, 0.80, 0.30, 0.20)
			case 1: // Defensive zoner: high/low blocks solidly, whiffs long pokes
				ai.Habits.Observe(0.75, 0.85, 0.65, 0.08, 0.12, 0.05, 0.60)
			case 2: // Jump-happy grappler: jumps frequently, weak throw tech
				ai.Habits.Observe(0.60, 0.45, 0.15, 0.72, 0.35, 0.10, 0.25)
			default: // Adaptive player: shifts habits cyclically
				phase := float64(round%60) / 60.0
				ai.Habits.Observe(0.35+0.4*phase, 0.75-0.4*phase, 0.30+0.3*phase, 0.25, 0.25+0.45*(1.0-phase), 0.20, 0.35)
			}

			dist := 44 + int(rng%140)
			recov := 0
			if (rng & 7) == 0 {
				recov = 5 + int((rng>>4)%12)
			}
			air := ((rng >> 8) % 10) < uint64(2+arch)
			if arch != 2 {
				air = ((rng >> 8) % 12) == 0
			}
			kdown := ((rng >> 12) & 7) == 1
			plus := 0
			if !kdown && ((rng>>15)&3) == 1 {
				plus = 1 + int((rng>>17)&3)
			}
			attacking := ((rng >> 20) & 7) == 2

			act := ai.Decide(Situation{
				Distance:       dist,
				Meter:          meter,
				PlusFrames:     plus,
				EnemyRecovery:  recov,
				EnemyAirborne:  air,
				EnemyKnockdown: kdown,
				EnemyAttacking: attacking,
			})

			meter -= moveTable[act.Move].MeterCost
			meter += moveTable[act.Move].MeterGain
			if meter < 0 {
				meter = 0
			} else if meter > 300 {
				meter = 300
			}

			evQ := uint64(int64(math.Round(act.EV * 16.0)))
			h = mix64(h, uint64(act.Move)|(uint64(act.State)<<8)|(uint64(act.Route.Len)<<16))
			h = mix64(h, uint64(act.Route.TotalDmg))
			h = mix64(h, evQ)
			for k := 0; k < act.Route.Len; k++ {
				h = mix64(h, uint64(act.Route.Moves[k]))
			}
		}
	}

	return h
}

func main() {}
