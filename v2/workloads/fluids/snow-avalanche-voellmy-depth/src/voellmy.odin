package main

import "core:math"
import "core:simd"

AvalancheState :: struct {
	h:     [NCELLS]f32, // flow depth (m)
	hu:    [NCELLS]f32, // x-momentum h*u
	hv:    [NCELLS]f32, // y-momentum h*v
	h_new: [NCELLS]f32,
	hu_n:  [NCELLS]f32,
	hv_n:  [NCELLS]f32,
	pmax:  [NCELLS]f32, // peak impact pressure (kPa)
	fx_h:  [NCELLS]f32,
	fx_hu: [NCELLS]f32,
	fx_hv: [NCELLS]f32,
	fy_h:  [NCELLS]f32,
	fy_hu: [NCELLS]f32,
	fy_hv: [NCELLS]f32,
}

H_DRY :: f32(1e-4)

avalanche_seed_slab :: proc "contextless" (st: ^AvalancheState) {
	z4 := f32x4(0)
	for i := 0; i < NCELLS; i += 4 {
		(^f32x4)(&st.h[i])^ = z4
		(^f32x4)(&st.hu[i])^ = z4
		(^f32x4)(&st.hv[i])^ = z4
		(^f32x4)(&st.pmax[i])^ = z4
	}

	// Elliptical snow release slab near upper headwall (x in 5..14, y in 24..40)
	for y in 22 ..< 42 {
		dy := f32(y - 32) / 9.0
		for x in 4 ..< 16 {
			dx := f32(x - 9) / 5.0
			r2 := dx * dx + dy * dy
			if r2 < 1.0 {
				idx := y * NX + x
				st.h[idx] = 2.8 * (1.0 - r2) + 0.35
			}
		}
	}
}

// Compute Rusanov (Local Lax-Friedrichs) shallow-snow interface fluxes with hydrostatic wet/dry bed reconstruction
compute_x_fluxes :: proc "contextless" (st: ^AvalancheState, dem: ^DemTerrain) {
	half_g := f32(0.5) * GRAV
	for y in 0 ..< NY {
		row := y * NX
		for x in 0 ..< NX - 1 {
			il := row + x
			ir := il + 1

			// Hydrostatic bed-slope reconstruction across interface
			zl := dem.z[il]
			zr := dem.z[ir]
			z_star := zl > zr ? zl : zr

			wl := st.h[il] + zl
			wr := st.h[ir] + zr
			hl := wl - z_star
			hr := wr - z_star
			if hl < 0 { hl = 0 }
			if hr < 0 { hr = 0 }
			if hl > st.h[il] { hl = st.h[il] }
			if hr > st.h[ir] { hr = st.h[ir] }

			ul: f32 = 0
			vl: f32 = 0
			if st.h[il] > H_DRY {
				inv := 1.0 / st.h[il]
				ul = st.hu[il] * inv
				vl = st.hv[il] * inv
			}
			ur: f32 = 0
			vr: f32 = 0
			if st.h[ir] > H_DRY {
				inv := 1.0 / st.h[ir]
				ur = st.hu[ir] * inv
				vr = st.hv[ir] * inv
			}

			cl := f32(math.sqrt(f64(GRAV * hl * dem.cos_t[il])))
			cr := f32(math.sqrt(f64(GRAV * hr * dem.cos_t[ir])))
			sl := (ul < 0 ? -ul : ul) + cl
			sr := (ur < 0 ? -ur : ur) + cr
			smax := sl > sr ? sl : sr

			fl_h := hl * ul
			fr_h := hr * ur
			fl_hu := hl * ul * ul + half_g * hl * hl * dem.cos_t[il]
			fr_hu := hr * ur * ur + half_g * hr * hr * dem.cos_t[ir]
			fl_hv := hl * ul * vl
			fr_hv := hr * ur * vr

			st.fx_h[il] = 0.5 * (fl_h + fr_h) - 0.5 * smax * (hr - hl)
			st.fx_hu[il] = 0.5 * (fl_hu + fr_hu) - 0.5 * smax * (hr * ur - hl * ul)
			st.fx_hv[il] = 0.5 * (fl_hv + fr_hv) - 0.5 * smax * (hr * vr - hl * vl)
		}
	}
}

compute_y_fluxes :: proc "contextless" (st: ^AvalancheState, dem: ^DemTerrain) {
	half_g := f32(0.5) * GRAV
	for y in 0 ..< NY - 1 {
		row := y * NX
		row_n := (y + 1) * NX
		for x in 0 ..< NX {
			ib := row + x
			it := row_n + x

			zb := dem.z[ib]
			zt := dem.z[it]
			z_star := zb > zt ? zb : zt

			wb := st.h[ib] + zb
			wt := st.h[it] + zt
			hb := wb - z_star
			ht := wt - z_star
			if hb < 0 { hb = 0 }
			if ht < 0 { ht = 0 }
			if hb > st.h[ib] { hb = st.h[ib] }
			if ht > st.h[it] { ht = st.h[it] }

			ub: f32 = 0
			vb: f32 = 0
			if st.h[ib] > H_DRY {
				inv := 1.0 / st.h[ib]
				ub = st.hu[ib] * inv
				vb = st.hv[ib] * inv
			}
			ut: f32 = 0
			vt: f32 = 0
			if st.h[it] > H_DRY {
				inv := 1.0 / st.h[it]
				ut = st.hu[it] * inv
				vt = st.hv[it] * inv
			}

			cb := f32(math.sqrt(f64(GRAV * hb * dem.cos_t[ib])))
			ct := f32(math.sqrt(f64(GRAV * ht * dem.cos_t[it])))
			sb := (vb < 0 ? -vb : vb) + cb
			st_spd := (vt < 0 ? -vt : vt) + ct
			smax := sb > st_spd ? sb : st_spd

			fb_h := hb * vb
			ft_h := ht * vt
			fb_hu := hb * ub * vb
			ft_hu := ht * ut * vt
			fb_hv := hb * vb * vb + half_g * hb * hb * dem.cos_t[ib]
			ft_hv := ht * vt * vt + half_g * ht * ht * dem.cos_t[it]

			st.fy_h[ib] = 0.5 * (fb_h + ft_h) - 0.5 * smax * (ht - hb)
			st.fy_hu[ib] = 0.5 * (fb_hu + ft_hu) - 0.5 * smax * (ht * ut - hb * ub)
			st.fy_hv[ib] = 0.5 * (fb_hv + ft_hv) - 0.5 * smax * (ht * vt - hb * vb)
		}
	}
}

// Advances one Voellmy-Salm time step using SIMD128 state update + Coulomb/Chézy basal drag
voellmy_step :: proc "contextless" (st: ^AvalancheState, dem: ^DemTerrain, dt, mu, xi: f32) {
	compute_x_fluxes(st, dem)
	compute_y_fluxes(st, dem)

	dt_inv_dx := f32x4(dt / DX)
	v_zero := f32x4(0)
	v_g := f32x4(GRAV)
	v_mu := f32x4(mu)
	v_inv_xi := f32x4(1.0 / xi)
	v_dt := f32x4(dt)
	v_hdry := f32x4(H_DRY)
	v_rho_kpa := f32x4(RHO_SNOW * 0.001)

	for y in 1 ..< NY - 1 {
		row := y * NX
		row_m := (y - 1) * NX
		for x := 1; x < NX - 4; x += 4 {
			idx := row + x

			h_c := (^f32x4)(&st.h[idx])^
			hu_c := (^f32x4)(&st.hu[idx])^
			hv_c := (^f32x4)(&st.hv[idx])^

			// Flux divergence in X and Y
			fx_h_r := (^f32x4)(&st.fx_h[idx])^
			fx_h_l := (^f32x4)(&st.fx_h[idx - 1])^
			fy_h_t := (^f32x4)(&st.fy_h[idx])^
			fy_h_b := (^f32x4)(&st.fy_h[row_m + x])^
			h_next := h_c - dt_inv_dx * ((fx_h_r - fx_h_l) + (fy_h_t - fy_h_b))
			h_next = simd.max(h_next, v_zero)

			fx_hu_r := (^f32x4)(&st.fx_hu[idx])^
			fx_hu_l := (^f32x4)(&st.fx_hu[idx - 1])^
			fy_hu_t := (^f32x4)(&st.fy_hu[idx])^
			fy_hu_b := (^f32x4)(&st.fy_hu[row_m + x])^

			fx_hv_r := (^f32x4)(&st.fx_hv[idx])^
			fx_hv_l := (^f32x4)(&st.fx_hv[idx - 1])^
			fy_hv_t := (^f32x4)(&st.fy_hv[idx])^
			fy_hv_b := (^f32x4)(&st.fy_hv[row_m + x])^

			// Gravity terrain-slope driving force: -g * h * grad(z)
			dzdx := (^f32x4)(&dem.dzdx[idx])^
			dzdy := (^f32x4)(&dem.dzdy[idx])^
			cos_t := (^f32x4)(&dem.cos_t[idx])^
			curv := (^f32x4)(&dem.curv[idx])^

			hu_star := hu_c - dt_inv_dx * ((fx_hu_r - fx_hu_l) + (fy_hu_t - fy_hu_b)) - v_dt * v_g * h_c * dzdx
			hv_star := hv_c - dt_inv_dx * ((fx_hv_r - fx_hv_l) + (fy_hv_t - fy_hv_b)) - v_dt * v_g * h_c * dzdy

			// Compute velocity magnitude & Voellmy friction (dry Coulomb + turbulent Chézy)
			wet := simd.lanes_gt(h_next, v_hdry)
			safe_h := simd.select(wet, h_next, f32x4(1.0))
			u := simd.select(wet, hu_star / safe_h, v_zero)
			v := simd.select(wet, hv_star / safe_h, v_zero)
			speed2 := u * u + v * v
			speed := simd.sqrt(speed2)

			// Normal acceleration includes topographic curvature centripetal boost
			normal_acc := simd.max(v_g * cos_t + speed2 * simd.max(curv, v_zero), v_zero)
			tau_coulomb := v_mu * h_next * normal_acc
			tau_turb := v_g * speed2 * v_inv_xi
			mom_mag := simd.sqrt(hu_star * hu_star + hv_star * hv_star)

			// Semi-implicit Voellmy friction clamping (prevents sign reversal at deposition)
			drag := v_dt * (tau_coulomb + tau_turb)
			scale := simd.select(
				simd.lanes_gt(mom_mag, drag + f32x4(1e-6)),
				(mom_mag - drag) / simd.max(mom_mag, f32x4(1e-6)),
				v_zero,
			)
			hu_next := simd.select(wet, hu_star * scale, v_zero)
			hv_next := simd.select(wet, hv_star * scale, v_zero)

			(^f32x4)(&st.h_new[idx])^ = h_next
			(^f32x4)(&st.hu_n[idx])^ = hu_next
			(^f32x4)(&st.hv_n[idx])^ = hv_next

			// Update peak dynamic + hydrostatic impact pressure (kPa)
			p_cur := v_rho_kpa * (f32x4(0.5) * speed2 + v_g * h_next * cos_t)
			p_prev := (^f32x4)(&st.pmax[idx])^
			(^f32x4)(&st.pmax[idx])^ = simd.max(p_prev, p_cur)
		}

		// Scalar tail for columns 61..62
		for x := NX - 3; x < NX - 1; x += 1 {
			idx := row + x
			h_c := st.h[idx]
			hu_c := st.hu[idx]
			hv_c := st.hv[idx]
			h_next := h_c - (dt / DX) * ((st.fx_h[idx] - st.fx_h[idx - 1]) + (st.fy_h[idx] - st.fy_h[row_m + x]))
			if h_next < 0 { h_next = 0 }
			hu_star := hu_c - (dt / DX) * ((st.fx_hu[idx] - st.fx_hu[idx - 1]) + (st.fy_hu[idx] - st.fy_hu[row_m + x])) - dt * GRAV * h_c * dem.dzdx[idx]
			hv_star := hv_c - (dt / DX) * ((st.fx_hv[idx] - st.fx_hv[idx - 1]) + (st.fy_hv[idx] - st.fy_hv[row_m + x])) - dt * GRAV * h_c * dem.dzdy[idx]
			if h_next > H_DRY {
				u := hu_star / h_next
				v := hv_star / h_next
				speed2 := u * u + v * v
				curv_pos := dem.curv[idx] > 0 ? dem.curv[idx] : 0
				nacc := GRAV * dem.cos_t[idx] + speed2 * curv_pos
				if nacc < 0 { nacc = 0 }
				drag := dt * (mu * h_next * nacc + GRAV * speed2 / xi)
				mom := f32(math.sqrt(f64(hu_star * hu_star + hv_star * hv_star)))
				scale := mom > drag + 1e-6 ? (mom - drag) / mom : 0
				st.hu_n[idx] = hu_star * scale
				st.hv_n[idx] = hv_star * scale
				p_cur := RHO_SNOW * 0.001 * (0.5 * speed2 + GRAV * h_next * dem.cos_t[idx])
				if p_cur > st.pmax[idx] { st.pmax[idx] = p_cur }
			} else {
				st.hu_n[idx] = 0
				st.hv_n[idx] = 0
			}
			st.h_new[idx] = h_next
		}
	}

	// Copy updated interior back (bulk copy)
	for y in 1 ..< NY - 1 {
		row := y * NX
		for x := 1; x < NX - 4; x += 4 {
			idx := row + x
			(^f32x4)(&st.h[idx])^ = (^f32x4)(&st.h_new[idx])^
			(^f32x4)(&st.hu[idx])^ = (^f32x4)(&st.hu_n[idx])^
			(^f32x4)(&st.hv[idx])^ = (^f32x4)(&st.hv_n[idx])^
		}
		for x := NX - 3; x < NX - 1; x += 1 {
			idx := row + x
			st.h[idx] = st.h_new[idx]
			st.hu[idx] = st.hu_n[idx]
			st.hv[idx] = st.hv_n[idx]
		}
	}
}
