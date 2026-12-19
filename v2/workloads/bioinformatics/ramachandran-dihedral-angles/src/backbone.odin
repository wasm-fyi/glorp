package main

MAX_RESIDUES :: 80

AminoType :: enum u8 {
	General = 0,
	Glycine = 1,
	Proline = 2,
}

RamaRegion :: enum u8 {
	CoreAlpha  = 0,
	CoreBeta   = 1,
	CoreLAlpha = 2,
	Allowed    = 3,
	Outlier    = 4,
}

BackboneChain :: struct {
	len:      int,
	aa_type:  [MAX_RESIDUES]AminoType,
	exp_phi:  [MAX_RESIDUES]f32,
	exp_psi:  [MAX_RESIDUES]f32,
	exp_omg:  [MAX_RESIDUES]f32,
	// SoA 3D coordinates (Angstroms) for N, CA, C backbone atoms
	nx, ny, nz:    [MAX_RESIDUES]f32,
	cax, cay, caz: [MAX_RESIDUES]f32,
	cx, cy, cz:    [MAX_RESIDUES]f32,
}

Vec3 :: struct {
	x, y, z: f32,
}

vec3_sub :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}
}

vec3_cross :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

vec3_norm :: #force_inline proc "contextless" (v: Vec3) -> Vec3 {
	l := sqrt_f32(v.x * v.x + v.y * v.y + v.z * v.z + 1e-12)
	return Vec3{v.x / l, v.y / l, v.z / l}
}

/// Natural Extension Reference Frame (NeRF) atom placement given 3 preceding atoms,
/// bond length `r`, bond angle `theta_deg`, and dihedral `dihedral_deg`.
nerf_place :: proc "contextless" (a, b, c: Vec3, r, theta_deg, dihedral_deg: f32) -> Vec3 {
	bc := vec3_norm(vec3_sub(c, b))
	ab := vec3_sub(b, a)
	n := vec3_norm(vec3_cross(ab, bc))
	m := vec3_cross(n, bc)

	sin_t, cos_t := sin_cos_f32(theta_deg * DEG_TO_RAD)
	sin_d, cos_d := sin_cos_f32(dihedral_deg * DEG_TO_RAD)

	// Local frame displacement from C
	d_bc := -r * cos_t
	d_m := r * sin_t * cos_d
	d_n := r * sin_t * sin_d

	return Vec3{
		c.x + d_bc * bc.x + d_m * m.x + d_n * n.x,
		c.y + d_bc * bc.y + d_m * m.y + d_n * n.y,
		c.z + d_bc * bc.z + d_m * m.z + d_n * n.z,
	}
}

/// Synthesizes a polypeptide chain of length `n` with secondary structure motifs & outliers
build_polypeptide :: proc "contextless" (chain: ^BackboneChain, n: int, profile: int) {
	chain.len = n

	// Standard Pauling-Corey backbone geometry
	R_N_CA :: f32(1.458)
	R_CA_C :: f32(1.525)
	R_C_N  :: f32(1.329)

	ANG_C_N_CA :: f32(121.7)
	ANG_N_CA_C :: f32(111.0)
	ANG_CA_C_N :: f32(116.2)

	for i := 0; i < n; i += 1 {
		aa := AminoType.General
		if i % 9 == 4 { aa = .Glycine }
		if i % 11 == 7 { aa = .Proline }
		chain.aa_type[i] = aa

		phi := f32(-60.0)
		psi := f32(-45.0)
		omg := f32(180.0)

		if profile == 0 {
			// Alpha-helix + loop turn
			if i >= n / 2 - 4 && i < n / 2 + 4 {
				phi = 58.0
				psi = 42.0 // Left-handed alpha turn
			} else {
				phi = -57.0 + f32((i % 5) - 2) * 2.5
				psi = -47.0 + f32((i % 4) - 2) * 2.5
			}
		} else if profile == 1 {
			// Antiparallel beta-sheet + cis-proline beta-hairpin
			if aa == .Proline && i % 22 == 7 {
				phi = -68.0
				psi = 148.0
				omg = 0.0 // Authentic cis-peptide proline bond
			} else {
				phi = -135.0 + f32((i % 5) - 2) * 3.0
				psi = 135.0 + f32((i % 4) - 2) * 3.0
			}
		} else {
			// Misfolded / noisy decoy with explicit Ramachandran steric outliers
			if i % 4 == 1 {
				phi = 85.0
				psi = -125.0 // Steric clash outlier
			} else if i % 4 == 2 {
				phi = 15.0
				psi = -15.0 // Eclipsed steric outlier
			} else {
				phi = -110.0
				psi = 120.0
			}
		}

		chain.exp_phi[i] = phi
		chain.exp_psi[i] = psi
		chain.exp_omg[i] = omg
	}

	// Place residue 0 explicitly in canonical XY plane
	p_n0 := Vec3{0.0, 0.0, 0.0}
	p_ca0 := Vec3{R_N_CA, 0.0, 0.0}
	sin_a, cos_a := sin_cos_f32((180.0 - ANG_N_CA_C) * DEG_TO_RAD)
	p_c0 := Vec3{p_ca0.x + R_CA_C * cos_a, R_CA_C * sin_a, 0.0}

	chain.nx[0] = p_n0.x; chain.ny[0] = p_n0.y; chain.nz[0] = p_n0.z
	chain.cax[0] = p_ca0.x; chain.cay[0] = p_ca0.y; chain.caz[0] = p_ca0.z
	chain.cx[0] = p_c0.x; chain.cy[0] = p_c0.y; chain.cz[0] = p_c0.z

	prev_n := p_n0
	prev_ca := p_ca0
	prev_c := p_c0

	for i := 1; i < n; i += 1 {
		// Place N_i using psi_{i-1} around CA_{i-1}-C_{i-1}
		cur_n := nerf_place(prev_n, prev_ca, prev_c, R_C_N, ANG_CA_C_N, chain.exp_psi[i - 1])
		// Place CA_i using omega_i around C_{i-1}-N_i
		cur_ca := nerf_place(prev_ca, prev_c, cur_n, R_N_CA, ANG_C_N_CA, chain.exp_omg[i])
		// Place C_i using phi_i around N_i-CA_i
		cur_c := nerf_place(prev_c, cur_n, cur_ca, R_CA_C, ANG_N_CA_C, chain.exp_phi[i])

		chain.nx[i] = cur_n.x; chain.ny[i] = cur_n.y; chain.nz[i] = cur_n.z
		chain.cax[i] = cur_ca.x; chain.cay[i] = cur_ca.y; chain.caz[i] = cur_ca.z
		chain.cx[i] = cur_c.x; chain.cy[i] = cur_c.y; chain.cz[i] = cur_c.z

		prev_n = cur_n
		prev_ca = cur_ca
		prev_c = cur_c
	}
}

/// Ramachandran region classifier following MolProbity / Richardson core & allowed polygons
classify_ramachandran :: proc "contextless" (phi, psi: f32, aa: AminoType) -> RamaRegion {
	// Core right-handed alpha-helix
	if phi >= -100.0 && phi <= -35.0 && psi >= -65.0 && psi <= -15.0 {
		return .CoreAlpha
	}
	// Core beta-sheet / PPII
	if phi >= -165.0 && phi <= -55.0 && psi >= 90.0 && psi <= 175.0 {
		return .CoreBeta
	}
	// Core left-handed alpha
	if phi >= 35.0 && phi <= 85.0 && psi >= 5.0 && psi <= 65.0 {
		return .CoreLAlpha
	}
	// Glycine has much broader allowed flexibility
	if aa == .Glycine {
		if (phi >= -180.0 && phi <= -40.0) || (phi >= 40.0 && phi <= 180.0) {
			if psi >= -180.0 && psi <= 180.0 && !(phi > -25.0 && phi < 25.0 && psi > -40.0 && psi < 40.0) {
				return .Allowed
			}
		}
	}
	// Proline restricted around phi ~ [-95, -40]
	if aa == .Proline {
		if phi >= -95.0 && phi <= -40.0 && ((psi >= -55.0 && psi <= 15.0) || (psi >= 110.0 && psi <= 175.0)) {
			return .Allowed
		}
		return .Outlier
	}
	// General generously allowed bridges
	if phi >= -165.0 && phi <= -45.0 && psi >= -75.0 && psi <= 175.0 {
		return .Allowed
	}
	if phi >= 30.0 && phi <= 95.0 && psi >= -20.0 && psi <= 85.0 {
		return .Allowed
	}
	return .Outlier
}
