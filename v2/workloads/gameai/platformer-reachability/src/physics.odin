package main

import "core:math"
import "core:simd"

F32x4 :: #simd[4]f32

TILE_SIZE :: 32.0
DT :: 1.0 / 60.0
GRAVITY :: -1600.0
JUMP_VY :: 620.0
SHORT_HOP_VY :: 440.0
RUN_VX :: 240.0
PLAYER_HW :: 10.0
PLAYER_H :: 28.0

MAX_PLATFORMS :: 64
MAX_MOVERS :: 8

Rect :: struct {
	x0, y0, x1, y1: f32,
	one_way:        bool,
	hazard:         bool,
}

MovingPlatform :: struct {
	base_x, base_y: f32,
	w, h:           f32,
	amp_x, amp_y:   f32,
	period_ticks:   i32,
	phase_ticks:    i32,
}

Level :: struct {
	rects:       [MAX_PLATFORMS]Rect,
	num_rects:   i32,
	movers:      [MAX_MOVERS]MovingPlatform,
	num_movers:  i32,
	width_px:    f32,
	height_px:   f32,
}

// SIMD 4-way AABB overlap check against packed rect bounds
aabb_overlap_4 :: #force_inline proc "contextless" (
	ax0, ay0, ax1, ay1: f32,
	bx0, by0, bx1, by1: F32x4,
) -> [4]bool {
	c0 := simd.lanes_lt(F32x4{ax0, ax0, ax0, ax0}, bx1)
	c1 := simd.lanes_gt(F32x4{ax1, ax1, ax1, ax1}, bx0)
	c2 := simd.lanes_lt(F32x4{ay0, ay0, ay0, ay0}, by1)
	c3 := simd.lanes_gt(F32x4{ay1, ay1, ay1, ay1}, by0)
	res := simd.to_array(c0 & c1 & c2 & c3)
	return [4]bool{res[0] != 0, res[1] != 0, res[2] != 0, res[3] != 0}
}

mover_rect_at :: #force_inline proc "contextless" (mp: MovingPlatform, tick: i32) -> Rect {
	t := f32((tick + mp.phase_ticks) % mp.period_ticks) / f32(mp.period_ticks)
	// Smooth C1 ping-pong wave via cubic smoothstep on triangle phase
	tri := 2.0 * t if t < 0.5 else 2.0 * (1.0 - t)
	u := tri * tri * (3.0 - 2.0 * tri)
	cx := mp.base_x + mp.amp_x * u
	cy := mp.base_y + mp.amp_y * u
	return Rect{x0 = cx, y0 = cy, x1 = cx + mp.w, y1 = cy + mp.h, one_way = false, hazard = false}
}

collides_solid :: proc "contextless" (lvl: ^Level, x0, y0, x1, y1: f32, hit_hazard: ^bool) -> bool {
	hit_hazard^ = false
	if x0 < 0.0 || x1 > lvl.width_px || y0 < 0.0 {
		if y0 < 0.0 { hit_hazard^ = true }
		return true
	}

	i: i32 = 0
	for ; i + 3 < lvl.num_rects; i += 4 {
		r0, r1, r2, r3 := lvl.rects[i], lvl.rects[i+1], lvl.rects[i+2], lvl.rects[i+3]
		ov := aabb_overlap_4(
			x0, y0, x1, y1,
			F32x4{r0.x0, r1.x0, r2.x0, r3.x0},
			F32x4{r0.y0, r1.y0, r2.y0, r3.y0},
			F32x4{r0.x1, r1.x1, r2.x1, r3.x1},
			F32x4{r0.y1, r1.y1, r2.y1, r3.y1},
		)
		for k in 0..<4 {
			if ov[k] {
				rk := lvl.rects[i + i32(k)]
				if rk.hazard {
					hit_hazard^ = true
					return true
				}
				if !rk.one_way {
					return true
				}
			}
		}
	}
	for ; i < lvl.num_rects; i += 1 {
		rk := lvl.rects[i]
		if x0 < rk.x1 && x1 > rk.x0 && y0 < rk.y1 && y1 > rk.y0 {
			if rk.hazard {
				hit_hazard^ = true
				return true
			}
			if !rk.one_way {
				return true
			}
		}
	}
	return false
}

// Checks if feet crossed down onto top surface y_top during [prev_y -> next_y]
find_landing_surface :: proc "contextless" (
	lvl: ^Level,
	cx: f32,
	prev_y, next_y: f32,
	tick: i32,
	out_y: ^f32,
	out_plat_idx: ^i32,
) -> bool {
	if next_y > prev_y { return false }
	fx0 := cx - PLAYER_HW + 1.0
	fx1 := cx + PLAYER_HW - 1.0
	best_y: f32 = -1.0e9
	best_idx: i32 = -1

	for i in 0..<lvl.num_rects {
		r := lvl.rects[i]
		if r.hazard { continue }
		if fx1 > r.x0 && fx0 < r.x1 {
			if prev_y >= r.y1 - 0.5 && next_y <= r.y1 + 0.5 {
				if r.y1 > best_y {
					best_y = r.y1
					best_idx = i
				}
			}
		}
	}

	if tick >= 0 {
		for mi in 0..<lvl.num_movers {
			mr := mover_rect_at(lvl.movers[mi], tick)
			if fx1 > mr.x0 && fx0 < mr.x1 {
				if prev_y >= mr.y1 - 2.5 && next_y <= mr.y1 + 2.5 {
					if mr.y1 > best_y {
						best_y = mr.y1
						best_idx = 1000 + mi
					}
				}
			}
		}
	}

	if best_idx >= 0 {
		out_y^ = best_y
		out_plat_idx^ = best_idx
		return true
	}
	return false
}

SimOutcome :: struct {
	landed:    bool,
	end_x:     f32,
	end_y:     f32,
	plat_idx:  i32,
	ticks:     i32,
	peak_y:    f32,
}

// Simulate ballistic arc (jump or ledge fall) in exact fixed-timestep physics
simulate_ballistic_arc :: proc "contextless" (
	lvl: ^Level,
	start_x, start_y: f32,
	vx, vy_init: f32,
	start_tick: i32,
	max_ticks: i32,
) -> SimOutcome {
	x := start_x
	y := start_y
	vy := vy_init
	peak_y := y
	haz := false

	for t in 1..=max_ticks {
		prev_y := y
		// Horizontal step
		nx := x + vx * DT
		if collides_solid(lvl, nx - PLAYER_HW, y + 1.0, nx + PLAYER_HW, y + PLAYER_H, &haz) {
			if haz { return SimOutcome{landed = false} }
			nx = x // slide vertically along wall
		}
		x = nx

		// Vertical step
		vy += GRAVITY * DT
		ny := y + vy * DT
		if ny > peak_y { peak_y = ny }

		if vy > 0.0 {
			// Check ceiling collision
			if collides_solid(lvl, x - PLAYER_HW, ny + 1.0, x + PLAYER_HW, ny + PLAYER_H, &haz) {
				if haz { return SimOutcome{landed = false} }
				vy = 0.0
				ny = y
			}
		} else {
			// Check landing on static or moving platform top
			land_y: f32 = 0.0
			pidx: i32 = -1
			tick_now := start_tick + t if start_tick >= 0 else -1
			if find_landing_surface(lvl, x, prev_y, ny, tick_now, &land_y, &pidx) {
				if !collides_solid(lvl, x - PLAYER_HW, land_y + 1.0, x + PLAYER_HW, land_y + PLAYER_H, &haz) {
					return SimOutcome{
						landed = true,
						end_x = x,
						end_y = land_y,
						plat_idx = pidx,
						ticks = t,
						peak_y = peak_y,
					}
				}
			}
			// Also check hazard touch while falling
			if collides_solid(lvl, x - PLAYER_HW, ny, x + PLAYER_HW, ny + PLAYER_H, &haz) {
				return SimOutcome{landed = false}
			}
		}
		y = ny
	}
	return SimOutcome{landed = false}
}
