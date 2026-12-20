package main

import "core:simd"

I32x4 :: #simd[4]i32

GRID_W :: 28
GRID_H :: 31
GRID_N :: GRID_W * GRID_H
TUNNEL_Y :: 14

Dir :: enum i32 {
	Up    = 0,
	Left  = 1,
	Down  = 2,
	Right = 3,
}

GhostMode :: enum i32 {
	Scatter    = 0,
	Chase      = 1,
	Frightened = 2,
}

Vec2i :: struct {
	x: i32,
	y: i32,
}

Ghost :: struct {
	id:      i32,
	pos:     Vec2i,
	dir:     Dir,
	scatter: Vec2i,
	eaten:   bool,
}

MazeData :: struct {
	walls:        [GRID_N]u8,
	pellets:      [GRID_N]u8, // 0=none, 1=dot, 2=power
	avail_mask:   [GRID_N]u8, // bit d = 1 if dir d walkable
	inter_count:  i32,
	pellet_total: i32,
}

@(rodata) DIR_DX := [4]i32{0, -1, 0, 1}
@(rodata) DIR_DY := [4]i32{-1, 0, 1, 0}
@(rodata) OPP_DIR := [4]Dir{.Down, .Right, .Up, .Left}

// Classic symmetric 28x31 Pac-Man style ASCII layout
@(rodata) MAZE_ROWS := [GRID_H]string{
	"############################",
	"#............##............#",
	"#.####.#####.##.#####.####.#",
	"#o####.#####.##.#####.####o#",
	"#.####.#####.##.#####.####.#",
	"#..........................#",
	"#.####.##.########.##.####.#",
	"#.####.##.########.##.####.#",
	"#......##....##....##......#",
	"######.##### ## #####.######",
	"######.##### ## #####.######",
	"######.##          ##.######",
	"######.## ######## ##.######",
	"######.## ######## ##.######",
	"      .   ########   .      ",
	"######.## ######## ##.######",
	"######.## ######## ##.######",
	"######.##          ##.######",
	"######.## ######## ##.######",
	"######.## ######## ##.######",
	"#............##............#",
	"#.####.#####.##.#####.####.#",
	"#.####.#####.##.#####.####o#",
	"#o..##................##..o#",
	"###.##.##.########.##.##.###",
	"###.##.##.########.##.##.###",
	"#......##....##....##......#",
	"#.##########.##.##########.#",
	"#.##########.##.##########.#",
	"#..........................#",
	"############################",
}

wrap_x :: #force_inline proc "contextless" (x: i32) -> i32 {
	if x < 0 { return GRID_W - 1 }
	if x >= GRID_W { return 0 }
	return x
}

init_maze :: proc "contextless" (m: ^MazeData) {
	m.inter_count = 0
	m.pellet_total = 0
	for y in 0..<i32(GRID_H) {
		row := MAZE_ROWS[y]
		for x in 0..<i32(GRID_W) {
			idx := y * GRID_W + x
			ch := row[x]
			if ch == '#' {
				m.walls[idx] = 1
				m.pellets[idx] = 0
			} else {
				m.walls[idx] = 0
				if ch == '.' {
					m.pellets[idx] = 1
					m.pellet_total += 1
				} else if ch == 'o' {
					m.pellets[idx] = 2
					m.pellet_total += 1
				} else {
					m.pellets[idx] = 0
				}
			}
		}
	}

	for y in 0..<i32(GRID_H) {
		for x in 0..<i32(GRID_W) {
			idx := y * GRID_W + x
			if m.walls[idx] != 0 {
				m.avail_mask[idx] = 0
				continue
			}
			mask: u8 = 0
			deg: i32 = 0
			for d in 0..<4 {
				nx := x + DIR_DX[d]
				ny := y + DIR_DY[d]
				if ny == TUNNEL_Y {
					nx = wrap_x(nx)
				}
				if nx >= 0 && nx < GRID_W && ny >= 0 && ny < GRID_H {
					if m.walls[ny * GRID_W + nx] == 0 {
						mask |= u8(1) << u8(d)
						deg += 1
					}
				}
			}
			m.avail_mask[idx] = mask
			if deg >= 3 {
				m.inter_count += 1
			}
		}
	}
}

step_pos :: #force_inline proc "contextless" (p: Vec2i, d: Dir) -> Vec2i {
	nx := p.x + DIR_DX[i32(d)]
	ny := p.y + DIR_DY[i32(d)]
	if ny == TUNNEL_Y {
		nx = wrap_x(nx)
	}
	return Vec2i{nx, ny}
}

// Classic 4-ghost targeting personalities
compute_ghost_target :: proc "contextless" (
	g: Ghost,
	blinky_pos: Vec2i,
	pac_pos: Vec2i,
	pac_dir: Dir,
	mode: GhostMode,
) -> Vec2i {
	if mode == .Scatter {
		return g.scatter
	}
	switch g.id {
	case 0: // Blinky: direct chase
		return pac_pos
	case 1: // Pinky: 4 tiles ahead (with classic Up-direction left overflow)
		tx := pac_pos.x + 4 * DIR_DX[i32(pac_dir)]
		ty := pac_pos.y + 4 * DIR_DY[i32(pac_dir)]
		if pac_dir == .Up {
			tx -= 4
		}
		return Vec2i{tx, ty}
	case 2: // Inky: double vector from Blinky through 2 tiles ahead of Pac-Man
		px := pac_pos.x + 2 * DIR_DX[i32(pac_dir)]
		py := pac_pos.y + 2 * DIR_DY[i32(pac_dir)]
		if pac_dir == .Up {
			px -= 2
		}
		return Vec2i{2 * px - blinky_pos.x, 2 * py - blinky_pos.y}
	case: // Clyde: chase if dist > 8 tiles, else retreat to scatter corner
		dx := g.pos.x - pac_pos.x
		dy := g.pos.y - pac_pos.y
		if dx * dx + dy * dy > 64 {
			return pac_pos
		}
		return g.scatter
	}
}

// SIMD evaluation of squared distances from the 4 candidate directions to target
choose_ghost_dir :: proc "contextless" (
	m: ^MazeData,
	g: Ghost,
	target: Vec2i,
	mode: GhostMode,
	rng: ^u64,
) -> Dir {
	idx := g.pos.y * GRID_W + g.pos.x
	mask := m.avail_mask[idx]
	opp := OPP_DIR[i32(g.dir)]

	// Vectorized 4-direction squared distance via #simd[4]i32
	cand_x := I32x4{
		g.pos.x + DIR_DX[0],
		g.pos.x + DIR_DX[1],
		g.pos.x + DIR_DX[2],
		g.pos.x + DIR_DX[3],
	}
	cand_y := I32x4{
		g.pos.y + DIR_DY[0],
		g.pos.y + DIR_DY[1],
		g.pos.y + DIR_DY[2],
		g.pos.y + DIR_DY[3],
	}
	tx := I32x4{target.x, target.x, target.x, target.x}
	ty := I32x4{target.y, target.y, target.y, target.y}
	dx := cand_x - tx
	dy := cand_y - ty
	dist2_arr := simd.to_array(dx * dx + dy * dy)

	if mode == .Frightened {
		// Deterministic pseudo-random legal non-reverse turn
		rng^ = rng^ * 6364136223846793005 + 1442695040888963407
		start := i32((rng^ >> 32) & 3)
		for k in 0..<4 {
			d := Dir((start + i32(k)) & 3)
			if d != opp && (mask & u8(1 << u8(d))) != 0 {
				return d
			}
		}
		return opp
	}

	best_dir := g.dir
	best_d2: i32 = 0x7FFFFFFF
	found := false
	for d in 0..<4 {
		dir := Dir(d)
		if dir == opp { continue }
		if (mask & u8(1 << u8(d))) == 0 { continue }
		d2 := dist2_arr[d]
		if !found || d2 < best_d2 {
			best_d2 = d2
			best_dir = dir
			found = true
		}
	}
	if !found {
		for d in 0..<4 {
			if (mask & u8(1 << u8(d))) != 0 {
				return Dir(d)
			}
		}
	}
	return best_dir
}

// Multi-source BFS from active ghosts to compute safety distance field
compute_ghost_bfs :: proc "contextless" (
	m: ^MazeData,
	ghosts: [4]Ghost,
	mode: GhostMode,
	dist_out: ^[GRID_N]i32,
	queue: ^[GRID_N]i32,
) {
	for i in 0..<GRID_N {
		dist_out[i] = 999
	}
	head: i32 = 0
	tail: i32 = 0
	for gi in 0..<4 {
		if mode == .Frightened && ghosts[gi].eaten { continue }
		gidx := ghosts[gi].pos.y * GRID_W + ghosts[gi].pos.x
		if dist_out[gidx] > 0 {
			dist_out[gidx] = 0
			queue[tail] = gidx
			tail += 1
		}
	}
	for head < tail {
		cur := queue[head]
		head += 1
		cx := cur % GRID_W
		cy := cur / GRID_W
		nd := dist_out[cur] + 1
		mask := m.avail_mask[cur]
		for d in 0..<4 {
			if (mask & u8(1 << u8(d))) == 0 { continue }
			nx := cx + DIR_DX[d]
			ny := cy + DIR_DY[d]
			if ny == TUNNEL_Y { nx = wrap_x(nx) }
			nidx := ny * GRID_W + nx
			if dist_out[nidx] > nd {
				dist_out[nidx] = nd
				queue[tail] = nidx
				tail += 1
			}
		}
	}
}

// Pac-Man BFS to nearest remaining pellet & evasive minimax tile evaluator
choose_pacman_dir :: proc "contextless" (
	m: ^MazeData,
	pac_pos: Vec2i,
	pac_dir: Dir,
	ghosts: [4]Ghost,
	mode: GhostMode,
	ghost_dist: ^[GRID_N]i32,
	pellet_dist: ^[GRID_N]i32,
	queue: ^[GRID_N]i32,
) -> Dir {
	// BFS from remaining pellets outward so every tile knows distance to nearest food
	for i in 0..<GRID_N {
		pellet_dist[i] = 999
	}
	head: i32 = 0
	tail: i32 = 0
	for i in 0..<GRID_N {
		if m.pellets[i] != 0 {
			pellet_dist[i] = 0
			queue[tail] = i32(i)
			tail += 1
		}
	}
	for head < tail {
		cur := queue[head]
		head += 1
		cx := cur % GRID_W
		cy := cur / GRID_W
		nd := pellet_dist[cur] + 1
		mask := m.avail_mask[cur]
		for d in 0..<4 {
			if (mask & u8(1 << u8(d))) == 0 { continue }
			nx := cx + DIR_DX[d]
			ny := cy + DIR_DY[d]
			if ny == TUNNEL_Y { nx = wrap_x(nx) }
			nidx := ny * GRID_W + nx
			if pellet_dist[nidx] > nd {
				pellet_dist[nidx] = nd
				queue[tail] = nidx
				tail += 1
			}
		}
	}

	// SIMD batch compute squared distance to all 4 ghosts from Pac-Man
	gx := I32x4{ghosts[0].pos.x, ghosts[1].pos.x, ghosts[2].pos.x, ghosts[3].pos.x}
	gy := I32x4{ghosts[0].pos.y, ghosts[1].pos.y, ghosts[2].pos.y, ghosts[3].pos.y}

	pidx := pac_pos.y * GRID_W + pac_pos.x
	mask := m.avail_mask[pidx]
	best_dir := pac_dir
	best_score: i32 = -1000000

	for d in 0..<4 {
		if (mask & u8(1 << u8(d))) == 0 { continue }
		dir := Dir(d)
		np := step_pos(pac_pos, dir)
		nidx := np.y * GRID_W + np.x

		pxv := I32x4{np.x, np.x, np.x, np.x}
		pyv := I32x4{np.y, np.y, np.y, np.y}
		dg := (pxv - gx) * (pxv - gx) + (pyv - gy) * (pyv - gy)
		dg_arr := simd.to_array(dg)
		min_euclid2 := dg_arr[0]
		for k in 1..<4 {
			if dg_arr[k] < min_euclid2 { min_euclid2 = dg_arr[k] }
		}

		gd := ghost_dist[nidx]
		pd := pellet_dist[nidx]

		// Count 1-step escape exits from candidate tile (avoid dead-end traps)
		exits: i32 = 0
		nmask := m.avail_mask[nidx]
		for ed in 0..<4 {
			if (nmask & u8(1 << u8(ed))) != 0 { exits += 1 }
		}

		score: i32 = 0
		if mode == .Frightened {
			// Hunt nearby ghosts, otherwise vacuum pellets
			score = 400 - gd * 35 - pd * 12
		} else {
			if gd <= 1 {
				score = -500000 + gd * 1000
			} else if gd <= 4 {
				score = gd * 2500 + exits * 200 - pd * 20 + min_euclid2 * 5
			} else {
				score = 20000 - pd * 90 + exits * 80 + min_euclid2
			}
			if m.pellets[nidx] == 1 { score += 120 }
			if m.pellets[nidx] == 2 {
				if gd <= 6 { score += 1200 } else { score += 180 }
			}
		}
		if dir == pac_dir { score += 15 } // mild momentum tie-breaker

		if score > best_score {
			best_score = score
			best_dir = dir
		}
	}
	return best_dir
}
