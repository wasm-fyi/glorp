package main

NUM_PLAYERS :: 64

mix64 :: proc "contextless" (h_in, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h = h ~ (h >> 33)
	h *= 0xff51afd7ed558ccd
	h = h ~ (h >> 33)
	return h
}

q_f64 :: proc "contextless" (x: f64, scale: f64) -> u64 {
	v := x * scale
	if v > 1e12 do v = 1e12
	if v < -1e12 do v = -1e12
	return u64(i64(v))
}

verify_known_answers :: proc "contextless" () -> bool {
	// 1. Official Glickman (2012) Glicko-2 §5 worked example:
	//    Player: r=1500, RD=200, vol=0.06
	//    Matches: (1400,30, W=1.0), (1550,100, L=0.0), (1700,300, L=0.0)
	//    Expected: r' = 1464.06, RD' = 151.52, vol' = 0.05999
	p := GlickoPlayer{1500.0, 200.0, 0.06}
	matches := [3]GlickoMatch{
		{1400.0, 30.0, 1.0},
		{1550.0, 100.0, 0.0},
		{1700.0, 300.0, 0.0},
	}
	res := glicko2_update(p, matches[:])
	if m_abs(res.rating - 1464.06) > 0.25 do return false
	if m_abs(res.rd - 151.52) > 0.25 do return false
	if m_abs(res.vol - 0.05999) > 0.0005 do return false

	// 2. TrueSkill 1v1 upset invariant: underdog win yields larger gain than favorite win
	fav := [2]TSPlayer{{35.0, 4.0}, {20.0, 4.0}}
	upset := [2]TSPlayer{{35.0, 4.0}, {20.0, 4.0}}
	tm := [MAX_TEAMS][MAX_TEAM_SIZE]int{{0, 0}, {1, 0}, {}, {}}
	sz := [MAX_TEAMS]int{1, 1, 0, 0}
	rk := [MAX_TEAMS]int{0, 1, 0, 0}
	trueskill_update_ranked(fav[:], tm, sz, rk, 2)
	fav_gain := fav[0].mu - 35.0

	tm_up := [MAX_TEAMS][MAX_TEAM_SIZE]int{{1, 0}, {0, 0}, {}, {}}
	trueskill_update_ranked(upset[:], tm_up, sz, rk, 2)
	upset_gain := upset[1].mu - 20.0

	if fav_gain <= 0.0 || upset_gain <= fav_gain do return false
	if fav[0].sigma >= 4.0 || upset[1].sigma >= 4.0 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_known_answers() do return 0xDEAD0001

	g_players: [NUM_PLAYERS]GlickoPlayer
	g_next: [NUM_PLAYERS]GlickoPlayer
	ts_players: [NUM_PLAYERS]TSPlayer
	true_skill: [NUM_PLAYERS]f64

	rng: u64 = 0x9E3779B97F4A7C15
	next_rand :: proc "contextless" (s: ^u64) -> u64 {
		x := s^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		s^ = x
		return x
	}

	// Initialize 64 tournament players with spread-out latent ground-truth skills
	for i := 0; i < NUM_PLAYERS; i += 1 {
		g_players[i] = GlickoPlayer{1500.0, 350.0, 0.06}
		ts_players[i] = TSPlayer{25.0, 25.0 / 3.0}
		true_skill[i] = 12.0 + 26.0 * (f64(i) / f64(NUM_PLAYERS - 1))
	}

	h: u64 = 0xcbf29ce484222325
	match_buf: [6]GlickoMatch

	// 12 tournament rating periods
	for period := 0; period < 12; period += 1 {
		// Deterministic permutation of player indices (Fisher-Yates)
		perm: [NUM_PLAYERS]int
		for i := 0; i < NUM_PLAYERS; i += 1 do perm[i] = i
		for i := NUM_PLAYERS - 1; i > 0; i -= 1 {
			j := int(next_rand(&rng) % u64(i + 1))
			perm[i], perm[j] = perm[j], perm[i]
		}

		// A. Glicko-2 Swiss-style 1v1 rounds (6 matches per player per rating period)
		for i := 0; i < NUM_PLAYERS; i += 1 {
			m_count := 0
			// Leave 2 players on a bye each period to exercise RD inflation
			if i != (period % NUM_PLAYERS) {
				for r := 0; r < 6; r += 1 {
					opp := perm[(i + 1 + r * 7) % NUM_PLAYERS]
					if opp == i do opp = (opp + 1) % NUM_PLAYERS
					// Logistic win probability from latent true_skill gap + deterministic roll
					diff := (true_skill[i] - true_skill[opp]) * 0.22
					p_win := 1.0 / (1.0 + m_exp(-diff))
					u := f64(next_rand(&rng) & 0xFFFF) / 65535.0
					score := 0.0
					if m_abs(u - p_win) < 0.04 {
						score = 0.5
					} else if u < p_win {
						score = 1.0
					}
					match_buf[m_count] = GlickoMatch{g_players[opp].rating, g_players[opp].rd, score}
					m_count += 1
				}
			}
			g_next[i] = glicko2_update(g_players[i], match_buf[:m_count])
		}
		for i := 0; i < NUM_PLAYERS; i += 1 {
			g_players[i] = g_next[i]
		}

		// B. TrueSkill 2v2 squad matches (16 matches across all 64 players)
		for g := 0; g < NUM_PLAYERS; g += 4 {
			a0 := perm[g]
			a1 := perm[g + 1]
			b0 := perm[g + 2]
			b1 := perm[g + 3]

			perf_a := true_skill[a0] + true_skill[a1] + (f64(next_rand(&rng) & 0xFF) / 255.0 - 0.5) * 6.0
			perf_b := true_skill[b0] + true_skill[b1] + (f64(next_rand(&rng) & 0xFF) / 255.0 - 0.5) * 6.0

			tm: [MAX_TEAMS][MAX_TEAM_SIZE]int
			sz := [MAX_TEAMS]int{2, 2, 0, 0}
			rk: [MAX_TEAMS]int
			if m_abs(perf_a - perf_b) < 1.2 {
				tm[0] = {a0, a1}
				tm[1] = {b0, b1}
				rk = {0, 0, 0, 0}
			} else if perf_a > perf_b {
				tm[0] = {a0, a1}
				tm[1] = {b0, b1}
				rk = {0, 1, 0, 0}
			} else {
				tm[0] = {b0, b1}
				tm[1] = {a0, a1}
				rk = {0, 1, 0, 0}
			}
			trueskill_update_ranked(ts_players[:], tm, sz, rk, 2)
		}

		// C. TrueSkill 4-team FFA matches (16 matches)
		for g := 0; g < NUM_PLAYERS; g += 4 {
			ids := [4]int{perm[g], perm[(g + 5) % NUM_PLAYERS], perm[(g + 11) % NUM_PLAYERS], perm[(g + 17) % NUM_PLAYERS]}
			// Ensure unique 4 players
			if ids[0] == ids[1] || ids[0] == ids[2] || ids[0] == ids[3] || ids[1] == ids[2] || ids[1] == ids[3] || ids[2] == ids[3] {
				ids = {g, (g + 1) % NUM_PLAYERS, (g + 2) % NUM_PLAYERS, (g + 3) % NUM_PLAYERS}
			}
			perfs: [4]f64
			for k := 0; k < 4; k += 1 {
				perfs[k] = true_skill[ids[k]] + (f64(next_rand(&rng) & 0xFF) / 255.0 - 0.5) * 4.5
			}
			// Sort 4 entrants descending by performance
			for a := 0; a < 4; a += 1 {
				for b := a + 1; b < 4; b += 1 {
					if perfs[b] > perfs[a] {
						perfs[a], perfs[b] = perfs[b], perfs[a]
						ids[a], ids[b] = ids[b], ids[a]
					}
				}
			}
			tm: [MAX_TEAMS][MAX_TEAM_SIZE]int
			sz := [MAX_TEAMS]int{1, 1, 1, 1}
			rk := [MAX_TEAMS]int{0, 1, 2, 3}
			for k := 0; k < 4; k += 1 {
				tm[k][0] = ids[k]
				if k > 0 && m_abs(perfs[k - 1] - perfs[k]) < 0.35 {
					rk[k] = rk[k - 1]
				}
			}
			trueskill_update_ranked(ts_players[:], tm, sz, rk, 4)
		}
	}

	// Verify skill ordering recovered: top-quartile true-skill players should exceed bottom-quartile
	if g_players[63].rating <= g_players[0].rating do return 0xDEAD0002
	if ts_players[63].mu <= ts_players[0].mu do return 0xDEAD0003

	for i := 0; i < NUM_PLAYERS; i += 1 {
		h = mix64(h, q_f64(g_players[i].rating, 100.0))
		h = mix64(h, q_f64(g_players[i].rd, 100.0))
		h = mix64(h, q_f64(g_players[i].vol, 100000.0))
		h = mix64(h, q_f64(ts_players[i].mu, 1000.0))
		h = mix64(h, q_f64(ts_players[i].sigma, 1000.0))
	}
	return h
}
