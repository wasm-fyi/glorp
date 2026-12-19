package main

FfnScratch :: struct {
	norm_x: [D_MODEL]f32,
	gate:   [D_FFN]f32,
	up:     [D_FFN]f32,
	down:   [D_MODEL]f32,
}

swiglu_ffn_step :: proc "contextless" (lw: ^MlaLayerWeights, fsc: ^FfnScratch, x: []f32) {
	rmsnorm_simd(x, lw.rms_ffn[:], fsc.norm_x[:], D_MODEL)

	for r := 0; r < D_FFN; r += 1 {
		g := simd_dot(lw.w_gate[r][:], fsc.norm_x[:], D_MODEL)
		u := simd_dot(lw.w_up[r][:], fsc.norm_x[:], D_MODEL)
		fsc.gate[r] = silu_det(g) * u
	}

	for r := 0; r < D_MODEL; r += 1 {
		fsc.down[r] = simd_dot(lw.w_down[r][:], fsc.gate[:], D_FFN)
	}

	simd_add_inplace(x, fsc.down[:], D_MODEL)
}
