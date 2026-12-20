package main

TS_BETA :: 25.0 / 6.0
TS_TAU  :: 25.0 / 300.0
TS_EPS  :: 0.75 // draw margin (~10% draw probability)

TSPlayer :: struct {
	mu:    f64,
	sigma: f64,
}

MAX_TEAMS :: 4
MAX_TEAM_SIZE :: 2

// Gaussian Precision-Mean (tau = mu / sigma^2, pi = 1 / sigma^2)
GaussianPM :: struct {
	tau: f64,
	pi:  f64,
}

gpm_from_ms :: proc "contextless" (mu, var: f64) -> GaussianPM {
	pi := 1.0 / m_max(var, 1e-9)
	return GaussianPM{mu * pi, pi}
}

gpm_mul :: proc "contextless" (a, b: GaussianPM) -> GaussianPM {
	return GaussianPM{a.tau + b.tau, a.pi + b.pi}
}

gpm_div :: proc "contextless" (a, b: GaussianPM) -> GaussianPM {
	return GaussianPM{a.tau - b.tau, m_max(a.pi - b.pi, 1e-12)}
}

// Factor-graph TrueSkill update across K ranked teams (ranks: smaller = better; ties share rank).
// Runs iterative Gaussian message passing along the team-difference chain until convergence.
trueskill_update_match :: proc "contextless" (
	teams: [][dynamic]int, // Unused dynamically; pass fixed indices below
) {}

trueskill_update_ranked :: proc "contextless" (
	players: []TSPlayer,
	team_members: [MAX_TEAMS][MAX_TEAM_SIZE]int,
	team_sizes: [MAX_TEAMS]int,
	team_ranks: [MAX_TEAMS]int,
	num_teams: int,
) {
	// 1. Prior -> Skill -> Performance -> Team Gaussian parameters
	team_prior: [MAX_TEAMS]GaussianPM
	player_perf_var: [MAX_TEAMS][MAX_TEAM_SIZE]f64
	player_prior_var: [MAX_TEAMS][MAX_TEAM_SIZE]f64

	for t := 0; t < num_teams; t += 1 {
		sum_mu := 0.0
		sum_var := 0.0
		sz := team_sizes[t]
		for j := 0; j < sz; j += 1 {
			pid := team_members[t][j]
			p := players[pid]
			// Dynamics additive variance tau^2
			p_var := p.sigma * p.sigma + TS_TAU * TS_TAU
			player_prior_var[t][j] = p_var
			// Performance variance p_var + beta^2
			perf_var := p_var + TS_BETA * TS_BETA
			player_perf_var[t][j] = perf_var
			sum_mu += p.mu
			sum_var += perf_var
		}
		team_prior[t] = gpm_from_ms(sum_mu, sum_var)
	}

	// 2. Pairwise rank-difference factors along sorted adjacent teams
	// Forward/backward messages between team[t] and diff factor[t] (for t in 0..num_teams-2)
	msg_to_diff_up: [MAX_TEAMS]GaussianPM   // factor t -> team t
	msg_to_diff_dn: [MAX_TEAMS]GaussianPM   // factor t -> team t+1
	for t := 0; t < num_teams; t += 1 {
		msg_to_diff_up[t] = GaussianPM{0.0, 0.0}
		msg_to_diff_dn[t] = GaussianPM{0.0, 0.0}
	}

	// 6 sweeps of loopy/chain message passing (exact in 1 sweep for 2 teams; converges for K=4)
	for sweep := 0; sweep < 6; sweep += 1 {
		for t := 0; t < num_teams - 1; t += 1 {
			// Marginal of team t excluding factor t, and team t+1 excluding factor t
			bel_t := gpm_mul(team_prior[t], msg_to_diff_up[t])
			if t > 0 {
				bel_t = gpm_mul(bel_t, msg_to_diff_dn[t - 1])
			}
			bel_t_excl := gpm_div(bel_t, msg_to_diff_up[t])

			bel_n := gpm_mul(team_prior[t + 1], msg_to_diff_dn[t])
			if t + 1 < num_teams - 1 {
				bel_n = gpm_mul(bel_n, msg_to_diff_up[t + 1])
			}
			bel_n_excl := gpm_div(bel_n, msg_to_diff_dn[t])

			mu_t := bel_t_excl.tau / bel_t_excl.pi
			var_t := 1.0 / bel_t_excl.pi
			mu_n := bel_n_excl.tau / bel_n_excl.pi
			var_n := 1.0 / bel_n_excl.pi

			// Difference d = T_t - T_{t+1}
			diff_mu := mu_t - mu_n
			diff_var := var_t + var_n
			c := m_sqrt(diff_var)
			norm_t := diff_mu / c

			is_draw := team_ranks[t] == team_ranks[t + 1]
			// Scale draw margin by sqrt(total players in pair)
			total_p := f64(team_sizes[t] + team_sizes[t + 1])
			eps_scaled := TS_EPS * m_sqrt(total_p * 0.5) / c

			v := is_draw ? v_within(norm_t, eps_scaled) : v_exceeds(norm_t, eps_scaled)
			w := is_draw ? w_within(norm_t, eps_scaled) : w_exceeds(norm_t, eps_scaled)
			if w >= 0.999999 do w = 0.999999

			// Updated difference Gaussian moments -> factor messages
			delta_pi := (w / (1.0 - w)) / diff_var
			delta_tau := (v / c + diff_mu * delta_pi) / (1.0 - w)

			// Project back to team t and team t+1
			new_pi_t := 1.0 / m_max(diff_var / m_max(w, 1e-9) - var_n, 1e-9)
			_ = new_pi_t
			// Exact Gaussian moment projection for linear difference T_t - T_{t+1}
			post_diff_var := diff_var * (1.0 - w)
			post_diff_mu := diff_mu + c * v
			// Update messages via KL-moment matching on team marginals:
			post_mu_t := mu_t + (var_t / c) * v
			post_var_t := m_max(var_t * (1.0 - (var_t / diff_var) * w), 1e-9)
			post_mu_n := mu_n - (var_n / c) * v
			post_var_n := m_max(var_n * (1.0 - (var_n / diff_var) * w), 1e-9)
			_ = post_diff_var
			_ = post_diff_mu
			_ = delta_pi
			_ = delta_tau

			msg_to_diff_up[t] = gpm_div(gpm_from_ms(post_mu_t, post_var_t), bel_t_excl)
			msg_to_diff_dn[t] = gpm_div(gpm_from_ms(post_mu_n, post_var_n), bel_n_excl)
		}
	}

	// 3. Propagate team posterior messages back down to each individual player
	for t := 0; t < num_teams; t += 1 {
		team_msg := GaussianPM{0.0, 0.0}
		if t > 0 {
			team_msg = gpm_mul(team_msg, msg_to_diff_dn[t - 1])
		}
		if t < num_teams - 1 {
			team_msg = gpm_mul(team_msg, msg_to_diff_up[t])
		}

		// Team marginal posterior
		team_post := gpm_mul(team_prior[t], team_msg)
		post_mu := team_post.tau / team_post.pi
		post_var := 1.0 / team_post.pi
		prior_mu := team_prior[t].tau / team_prior[t].pi
		prior_var := 1.0 / team_prior[t].pi

		delta_mu_team := post_mu - prior_mu
		var_reduction := m_max(0.0, prior_var - post_var)

		sz := team_sizes[t]
		for j := 0; j < sz; j += 1 {
			pid := team_members[t][j]
			p_var := player_prior_var[t][j]
			frac := p_var / m_max(prior_var, 1e-9)
			players[pid].mu += frac * delta_mu_team
			new_var := m_max(1e-4, p_var * (1.0 - frac * (var_reduction / m_max(prior_var, 1e-9))))
			players[pid].sigma = m_sqrt(new_var)
		}
	}
}
