package main

system_dim :: proc "contextless" (sys: Chem_System_Id) -> int {
	switch sys {
	case .Robertson:
		return 3
	case .Oregonator:
		return 3
	case .Hires:
		return 8
	case .Stratospheric_Ozone:
		return 6
	}
	return 3
}

system_init :: proc "contextless" (sys: Chem_System_Id, y0: ^[MAX_DIM]f64) -> (t0, t1, rtol, atol: f64) {
	for i := 0; i < MAX_DIM; i += 1 {
		y0[i] = 0.0
	}
	switch sys {
	case .Robertson:
		// Classic stiff Robertson chemical kinetics (stiffness ratio ~1e9)
		y0[0] = 1.0
		y0[1] = 0.0
		y0[2] = 0.0
		return 0.0, 1.0e5, 1.0e-7, 1.0e-11
	case .Oregonator:
		// Belousov-Zhabotinsky stiff chemical oscillator
		y0[0] = 1.0
		y0[1] = 2.0
		y0[2] = 3.0
		return 0.0, 360.0, 1.0e-7, 1.0e-10
	case .Hires:
		// Hairer & Wanner 8-species plant photomorphogenesis / radical chain
		y0[0] = 1.0
		y0[7] = 0.0057
		return 0.0, 321.8122, 1.0e-7, 1.0e-10
	case .Stratospheric_Ozone:
		// 6-species atmospheric photochemistry [O, O3, NO, NO2, OH, HO2] (normalized units, t in [0, 72000]s)
		y0[0] = 1.0e-4
		y0[1] = 3.5
		y0[2] = 0.012
		y0[3] = 0.008
		y0[4] = 2.0e-4
		y0[5] = 4.0e-4
		return 0.0, 43200.0, 1.0e-6, 1.0e-10
	}
	return 0.0, 1.0, 1e-6, 1e-9
}

eval_rhs :: proc "contextless" (sys: Chem_System_Id, t: f64, y: ^[MAX_DIM]f64, dy: ^[MAX_DIM]f64) {
	switch sys {
	case .Robertson:
		y1, y2, y3 := y[0], y[1], y[2]
		dy[0] = -0.04 * y1 + 1.0e4 * y2 * y3
		dy[1] = 0.04 * y1 - 1.0e4 * y2 * y3 - 3.0e7 * y2 * y2
		dy[2] = 3.0e7 * y2 * y2
	case .Oregonator:
		y1, y2, y3 := y[0], y[1], y[2]
		dy[0] = 77.27 * (y2 + y1 * (1.0 - 8.375e-6 * y1 - y2))
		dy[1] = (y3 - (1.0 + y1) * y2) / 77.27
		dy[2] = 0.161 * (y1 - y3)
	case .Hires:
		y1, y2, y3, y4, y5, y6, y7, y8 := y[0], y[1], y[2], y[3], y[4], y[5], y[6], y[7]
		dy[0] = -1.71 * y1 + 0.43 * y2 + 8.32 * y3 + 0.0007
		dy[1] = 1.71 * y1 - 8.75 * y2
		dy[2] = -10.03 * y3 + 0.43 * y4 + 0.035 * y5
		dy[3] = 8.32 * y2 + 1.71 * y3 - 1.12 * y4
		dy[4] = -1.745 * y5 + 0.43 * y6 + 0.43 * y7
		dy[5] = -280.0 * y6 * y8 + 0.69 * y4 + 1.71 * y5 - 0.43 * y6 + 0.69 * y7
		dy[6] = 280.0 * y6 * y8 - 1.81 * y7
		dy[7] = -280.0 * y6 * y8 + 1.81 * y7
	case .Stratospheric_Ozone:
		// Diurnal solar elevation modulation over 12-hour daylight cycle (43200 s)
		s_ang := w_sin(PI * t / 43200.0)
		sun := s_ang > 0.0 ? w_pow_frac(s_ang, 0.7) : 0.0
		j_o2 := 1.2e-5 * sun
		j_o3 := 6.5e-2 * sun
		j_no2 := 1.4e-2 * sun

		o, o3, no, no2, oh, ho2 := y[0], y[1], y[2], y[3], y[4], y[5]
		o2_const := 20.0
		p_ho := 2.5e-4 * sun + 1.0e-6

		r_o_o2 := 1.8e-1 * o * o2_const
		r_o_o3 := 1.2e-2 * o * o3
		r_no_o3 := 1.5e-2 * no * o3
		r_o_no2 := 2.2e-1 * o * no2
		r_oh_o3 := 8.0e-3 * oh * o3
		r_ho2_o3 := 2.5e-3 * ho2 * o3
		r_ho2_no := 1.6e-1 * ho2 * no
		r_oh_ho2 := 9.0e-1 * oh * ho2

		dy[0] = 2.0 * j_o2 * o2_const + j_o3 * o3 + j_no2 * no2 - r_o_o2 - r_o_o3 - r_o_no2
		dy[1] = r_o_o2 - j_o3 * o3 - r_o_o3 - r_no_o3 - r_oh_o3 - r_ho2_o3
		dy[2] = j_no2 * no2 - r_no_o3 - r_ho2_no + r_o_no2
		dy[3] = -dy[2]
		dy[4] = p_ho - r_oh_o3 + r_ho2_o3 + r_ho2_no - r_oh_ho2
		dy[5] = p_ho + r_oh_o3 - r_ho2_o3 - r_ho2_no - r_oh_ho2
	}
}
