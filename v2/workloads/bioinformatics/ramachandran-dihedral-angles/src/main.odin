package main

fnv1a_u64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

abs_angle_diff :: #force_inline proc "contextless" (a, b: f32) -> f32 {
	d := a - b
	for d > 180.0 { d -= 360.0 }
	for d < -180.0 { d += 360.0 }
	return d if d >= 0.0 else -d
}

g_chain: BackboneChain

@export
benchmark :: proc "c" () -> u64 {
	init_atan_lut()

	h := u64(14695981039346656037)
	total_core := u32(0)
	total_outliers := u32(0)
	total_cis := u32(0)

	profiles := [4]int{0, 1, 0, 2}
	lengths := [4]int{65, 65, 49, 65}

	for p_idx := 0; p_idx < 4; p_idx += 1 {
		n := lengths[p_idx]
		build_polypeptide(&g_chain, n, profiles[p_idx])

		// Evaluate interior residues i = 1 .. n - 2 in batches of 4 via SIMD128
		i := 1
		for ; i + 3 <= n - 2; i += 4 {
			// 1) Phi_i: (C_{i-1}, N_i, CA_i, C_i)
			phis := dihedral_4x_simd(
				F32x4{g_chain.cx[i - 1], g_chain.cx[i], g_chain.cx[i + 1], g_chain.cx[i + 2]},
				F32x4{g_chain.cy[i - 1], g_chain.cy[i], g_chain.cy[i + 1], g_chain.cy[i + 2]},
				F32x4{g_chain.cz[i - 1], g_chain.cz[i], g_chain.cz[i + 1], g_chain.cz[i + 2]},
				F32x4{g_chain.nx[i],     g_chain.nx[i + 1], g_chain.nx[i + 2], g_chain.nx[i + 3]},
				F32x4{g_chain.ny[i],     g_chain.ny[i + 1], g_chain.ny[i + 2], g_chain.ny[i + 3]},
				F32x4{g_chain.nz[i],     g_chain.nz[i + 1], g_chain.nz[i + 2], g_chain.nz[i + 3]},
				F32x4{g_chain.cax[i],    g_chain.cax[i + 1], g_chain.cax[i + 2], g_chain.cax[i + 3]},
				F32x4{g_chain.cay[i],    g_chain.cay[i + 1], g_chain.cay[i + 2], g_chain.cay[i + 3]},
				F32x4{g_chain.caz[i],    g_chain.caz[i + 1], g_chain.caz[i + 2], g_chain.caz[i + 3]},
				F32x4{g_chain.cx[i],     g_chain.cx[i + 1], g_chain.cx[i + 2], g_chain.cx[i + 3]},
				F32x4{g_chain.cy[i],     g_chain.cy[i + 1], g_chain.cy[i + 2], g_chain.cy[i + 3]},
				F32x4{g_chain.cz[i],     g_chain.cz[i + 1], g_chain.cz[i + 2], g_chain.cz[i + 3]},
			)

			// 2) Psi_i: (N_i, CA_i, C_i, N_{i+1})
			psis := dihedral_4x_simd(
				F32x4{g_chain.nx[i],     g_chain.nx[i + 1], g_chain.nx[i + 2], g_chain.nx[i + 3]},
				F32x4{g_chain.ny[i],     g_chain.ny[i + 1], g_chain.ny[i + 2], g_chain.ny[i + 3]},
				F32x4{g_chain.nz[i],     g_chain.nz[i + 1], g_chain.nz[i + 2], g_chain.nz[i + 3]},
				F32x4{g_chain.cax[i],    g_chain.cax[i + 1], g_chain.cax[i + 2], g_chain.cax[i + 3]},
				F32x4{g_chain.cay[i],    g_chain.cay[i + 1], g_chain.cay[i + 2], g_chain.cay[i + 3]},
				F32x4{g_chain.caz[i],    g_chain.caz[i + 1], g_chain.caz[i + 2], g_chain.caz[i + 3]},
				F32x4{g_chain.cx[i],     g_chain.cx[i + 1], g_chain.cx[i + 2], g_chain.cx[i + 3]},
				F32x4{g_chain.cy[i],     g_chain.cy[i + 1], g_chain.cy[i + 2], g_chain.cy[i + 3]},
				F32x4{g_chain.cz[i],     g_chain.cz[i + 1], g_chain.cz[i + 2], g_chain.cz[i + 3]},
				F32x4{g_chain.nx[i + 1], g_chain.nx[i + 2], g_chain.nx[i + 3], g_chain.nx[i + 4]},
				F32x4{g_chain.ny[i + 1], g_chain.ny[i + 2], g_chain.ny[i + 3], g_chain.ny[i + 4]},
				F32x4{g_chain.nz[i + 1], g_chain.nz[i + 2], g_chain.nz[i + 3], g_chain.nz[i + 4]},
			)

			// 3) Omega_i: (CA_{i-1}, C_{i-1}, N_i, CA_i)
			omgs := dihedral_4x_simd(
				F32x4{g_chain.cax[i - 1], g_chain.cax[i], g_chain.cax[i + 1], g_chain.cax[i + 2]},
				F32x4{g_chain.cay[i - 1], g_chain.cay[i], g_chain.cay[i + 1], g_chain.cay[i + 2]},
				F32x4{g_chain.caz[i - 1], g_chain.caz[i], g_chain.caz[i + 1], g_chain.caz[i + 2]},
				F32x4{g_chain.cx[i - 1],  g_chain.cx[i],  g_chain.cx[i + 1],  g_chain.cx[i + 2]},
				F32x4{g_chain.cy[i - 1],  g_chain.cy[i],  g_chain.cy[i + 1],  g_chain.cy[i + 2]},
				F32x4{g_chain.cz[i - 1],  g_chain.cz[i],  g_chain.cz[i + 1],  g_chain.cz[i + 2]},
				F32x4{g_chain.nx[i],      g_chain.nx[i + 1], g_chain.nx[i + 2], g_chain.nx[i + 3]},
				F32x4{g_chain.ny[i],      g_chain.ny[i + 1], g_chain.ny[i + 2], g_chain.ny[i + 3]},
				F32x4{g_chain.nz[i],      g_chain.nz[i + 1], g_chain.nz[i + 2], g_chain.nz[i + 3]},
				F32x4{g_chain.cax[i],     g_chain.cax[i + 1], g_chain.cax[i + 2], g_chain.cax[i + 3]},
				F32x4{g_chain.cay[i],     g_chain.cay[i + 1], g_chain.cay[i + 2], g_chain.cay[i + 3]},
				F32x4{g_chain.caz[i],     g_chain.caz[i + 1], g_chain.caz[i + 2], g_chain.caz[i + 3]},
			)

			for k := 0; k < 4; k += 1 {
				idx := i + k
				// Verify SIMD+LUT angle matches forward NeRF ground truth within 0.5 deg
				if abs_angle_diff(phis[k], g_chain.exp_phi[idx]) > 0.5 ||
				   abs_angle_diff(psis[k], g_chain.exp_psi[idx]) > 0.5 ||
				   abs_angle_diff(omgs[k], g_chain.exp_omg[idx]) > 0.5 {
					return u64(0xDEAD_0001_0000_0000) | (u64(p_idx) << 16) | u64(idx)
				}

				reg := classify_ramachandran(phis[k], psis[k], g_chain.aa_type[idx])
				switch reg {
				case .CoreAlpha, .CoreBeta, .CoreLAlpha:
					total_core += 1
				case .Outlier:
					total_outliers += 1
				case .Allowed:
				}
				if abs_angle_diff(omgs[k], 0.0) < 30.0 {
					total_cis += 1
				}

				qphi := i64(phis[k] * 100.0)
				qpsi := i64(psis[k] * 100.0)
				qomg := i64(omgs[k] * 100.0)
				h = fnv1a_u64(h, transmute(u64)qphi)
				h = fnv1a_u64(h, transmute(u64)qpsi)
				h = fnv1a_u64(h, transmute(u64)qomg)
				h = fnv1a_u64(h, u64(reg))
			}
		}
	}

	// Verify both core conformations and decoy outliers were detected
	if total_core < 100 || total_outliers < 20 || total_cis == 0 {
		return u64(0xDEAD_0002_0000_0000) | (u64(total_core) << 16) | u64(total_outliers)
	}

	h = fnv1a_u64(h, u64(total_core))
	h = fnv1a_u64(h, u64(total_outliers))
	h = fnv1a_u64(h, u64(total_cis))
	return h
}
