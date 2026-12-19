package main

fnv1a_u64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	x := h ~ v
	return x * 1099511628211
}

@(export)
benchmark :: proc "c" () -> u64 {
	maze: MazeData
	init_maze(&maze)

	// Sanity verify intersection count & pellet count
	if maze.pellet_total < 200 || maze.inter_count < 20 {
		return 0xDEAD0001
	}

	// Unit-check classic 4-ghost target personalities
	pac := Vec2i{14, 23}
	pdir := Dir.Up
	blinky := Ghost{id = 0, pos = Vec2i{14, 17}, dir = .Left, scatter = Vec2i{25, -3}}
	pinky := Ghost{id = 1, pos = Vec2i{13, 14}, dir = .Right, scatter = Vec2i{2, -3}}
	inky := Ghost{id = 2, pos = Vec2i{11, 14}, dir = .Up, scatter = Vec2i{27, 31}}
	clyde := Ghost{id = 3, pos = Vec2i{16, 14}, dir = .Down, scatter = Vec2i{0, 31}}

	// Pinky up-overflow check: (14, 23) + 4 Up -> (10, 19)
	pt := compute_ghost_target(pinky, blinky.pos, pac, .Up, .Chase)
	if pt.x != 10 || pt.y != 19 { return 0xDEAD0002 }

	// Inky check: 2 ahead + Up overflow = (12, 21), 2*(12,21)-(14,17) = (10, 25)
	it := compute_ghost_target(inky, blinky.pos, pac, .Up, .Chase)
	if it.x != 10 || it.y != 25 { return 0xDEAD0003 }

	// Clyde close-range retreat (<8 tiles from (14,23)) -> scatter (0, 31)
	clyde_close := Ghost{id = 3, pos = Vec2i{15, 20}, dir = .Left, scatter = Vec2i{0, 31}}
	ct_close := compute_ghost_target(clyde_close, blinky.pos, pac, .Up, .Chase)
	if ct_close.x != 0 || ct_close.y != 31 { return 0xDEAD0004 }

	// Full 360-tick simulation with Scatter/Chase/Frightened FSM
	ghosts := [4]Ghost{
		{id = 0, pos = Vec2i{13, 11}, dir = .Left, scatter = Vec2i{25, -3}},
		{id = 1, pos = Vec2i{14, 11}, dir = .Right, scatter = Vec2i{2, -3}},
		{id = 2, pos = Vec2i{12, 11}, dir = .Left, scatter = Vec2i{27, 31}},
		{id = 3, pos = Vec2i{15, 11}, dir = .Right, scatter = Vec2i{0, 31}},
	}
	pac_pos := Vec2i{13, 23}
	pac_dir := Dir.Left
	fright_timer: i32 = 0
	score: u64 = 0
	pellets_eaten: u64 = 0
	ghosts_eaten: u64 = 0
	mode_switches: u64 = 0
	prev_wave_mode := GhostMode.Scatter

	ghost_dist: [GRID_N]i32
	pellet_dist: [GRID_N]i32
	bfs_q: [GRID_N]i32
	rng: u64 = 0xCAFEBABE12345678
	h: u64 = 14695981039346656037

	for tick in 0..<360 {
		// Wave schedule: Scatter 24 -> Chase 64 -> Scatter 20 -> Chase 64 -> Scatter 16 -> Chase
		wave_phase := tick % 188
		wave_mode := GhostMode.Scatter if (wave_phase < 24 || (wave_phase >= 88 && wave_phase < 108) || (wave_phase >= 172)) else GhostMode.Chase
		if wave_mode != prev_wave_mode {
			mode_switches += 1
			for gi in 0..<4 {
				ghosts[gi].dir = OPP_DIR[i32(ghosts[gi].dir)]
			}
			prev_wave_mode = wave_mode
		}

		active_mode := GhostMode.Frightened if fright_timer > 0 else wave_mode
		if fright_timer > 0 { fright_timer -= 1 }

		compute_ghost_bfs(&maze, ghosts, active_mode, &ghost_dist, &bfs_q)
		pac_dir = choose_pacman_dir(&maze, pac_pos, pac_dir, ghosts, active_mode, &ghost_dist, &pellet_dist, &bfs_q)
		pac_pos = step_pos(pac_pos, pac_dir)

		pidx := pac_pos.y * GRID_W + pac_pos.x
		if maze.walls[pidx] != 0 { return 0xDEAD0005 }
		if maze.pellets[pidx] == 1 {
			maze.pellets[pidx] = 0
			score += 10
			pellets_eaten += 1
		} else if maze.pellets[pidx] == 2 {
			maze.pellets[pidx] = 0
			score += 50
			pellets_eaten += 1
			fright_timer = 26
			for gi in 0..<4 {
				ghosts[gi].eaten = false
				ghosts[gi].dir = OPP_DIR[i32(ghosts[gi].dir)]
			}
		}

		// Move ghosts (slower when frightened: skip odd ticks)
		move_ghosts := (active_mode != .Frightened) || ((tick & 1) == 0)
		if move_ghosts {
			blinky_pos := ghosts[0].pos
			for gi in 0..<4 {
				t := compute_ghost_target(ghosts[gi], blinky_pos, pac_pos, pac_dir, active_mode)
				nd := choose_ghost_dir(&maze, ghosts[gi], t, active_mode, &rng)
				ghosts[gi].dir = nd
				ghosts[gi].pos = step_pos(ghosts[gi].pos, nd)
				gidx := ghosts[gi].pos.y * GRID_W + ghosts[gi].pos.x
				if maze.walls[gidx] != 0 { return 0xDEAD0006 }

				if ghosts[gi].pos.x == pac_pos.x && ghosts[gi].pos.y == pac_pos.y {
					if active_mode == .Frightened && !ghosts[gi].eaten {
						ghosts[gi].eaten = true
						ghosts[gi].pos = Vec2i{13, 11}
						ghosts_eaten += 1
						score += 200
					}
				}
			}
		}

		h = fnv1a_u64(h, u64(pac_pos.x) | (u64(pac_pos.y) << 8))
		for gi in 0..<4 {
			h = fnv1a_u64(h, u64(ghosts[gi].pos.x) | (u64(ghosts[gi].pos.y) << 8) | (u64(i32(ghosts[gi].dir)) << 16))
		}
	}

	h = fnv1a_u64(h, score)
	h = fnv1a_u64(h, pellets_eaten)
	h = fnv1a_u64(h, ghosts_eaten)
	h = fnv1a_u64(h, mode_switches)
	return h
}
