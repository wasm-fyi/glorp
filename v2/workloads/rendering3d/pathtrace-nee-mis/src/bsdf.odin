package main

// Reference-types procedure pointers for polymorphic BSDF evaluation & importance sampling
BsdfEvalProc :: proc "contextless" (mat: Material, onb: ONB, wo, wi: Vec3) -> (Vec3, f32)
BsdfSampleProc :: proc "contextless" (mat: Material, onb: ONB, wo: Vec3, u1, u2, u3: f32) -> (Vec3, Vec3, f32, bool)

// Trowbridge-Reitz GGX normal distribution D(h)
ggx_d :: #force_inline proc "contextless" (ndoth, alpha: f32) -> f32 {
	if ndoth <= 0.0 do return 0.0
	a2 := alpha * alpha
	d := ndoth * ndoth * (a2 - 1.0) + 1.0
	return a2 / max_f32(PI * d * d, 1e-10)
}

// Smith GGX height-correlated masking-shadowing G2(wo, wi)
ggx_g2 :: #force_inline proc "contextless" (ndotv, ndotl, alpha: f32) -> f32 {
	if ndotv <= 0.0 || ndotl <= 0.0 do return 0.0
	a2 := alpha * alpha
	gv := ndotl * sqrt_f32(ndotv * ndotv * (1.0 - a2) + a2)
	gl := ndotv * sqrt_f32(ndotl * ndotl * (1.0 - a2) + a2)
	return (2.0 * ndotv * ndotl) / max_f32(gv + gl, 1e-8)
}

// Schlick Fresnel approximation
fresnel_schlick :: #force_inline proc "contextless" (cos_t: f32, f0: Vec3) -> Vec3 {
	m := clamp_f32(1.0 - cos_t, 0.0, 1.0)
	m2 := m * m
	m5 := m2 * m2 * m
	return f0 + (Vec3{1, 1, 1} - f0) * m5
}

// Cosine-weighted hemisphere sampling in local frame (z = normal)
sample_cosine_hemisphere :: #force_inline proc "contextless" (u1, u2: f32) -> Vec3 {
	r := sqrt_f32(max_f32(u1, 0.0))
	phi := TWO_PI * u2
	x := r * cos_f32(phi)
	y := r * sin_f32(phi)
	z := sqrt_f32(max_f32(0.0, 1.0 - u1))
	return Vec3{x, y, z}
}

// GGX microfacet half-vector importance sampling: p(h) = D(h) * cos(theta_h)
sample_ggx_half :: #force_inline proc "contextless" (alpha, u1, u2: f32) -> Vec3 {
	a2 := alpha * alpha
	u := min_f32(u1, 0.99999)
	cos2 := (1.0 - u) / (1.0 + (a2 - 1.0) * u)
	cos_t := sqrt_f32(max_f32(cos2, 0.0))
	sin_t := sqrt_f32(max_f32(0.0, 1.0 - cos2))
	phi := TWO_PI * u2
	return Vec3{sin_t * cos_f32(phi), sin_t * sin_f32(phi), cos_t}
}

// ---------------------------------------------------------------------------
// BSDF 0: Lambertian Diffuse
// ---------------------------------------------------------------------------
eval_lambertian :: proc "contextless" (mat: Material, onb: ONB, wo, wi: Vec3) -> (Vec3, f32) {
	ndotl := v3_dot(onb.n, wi)
	ndotv := v3_dot(onb.n, wo)
	if ndotl <= 0.0 || ndotv <= 0.0 do return Vec3{}, 0.0
	return mat.albedo * INV_PI, ndotl * INV_PI
}

sample_lambertian :: proc "contextless" (mat: Material, onb: ONB, wo: Vec3, u1, u2, u3: f32) -> (Vec3, Vec3, f32, bool) {
	_ = u3
	if v3_dot(onb.n, wo) <= 0.0 do return Vec3{}, Vec3{}, 0.0, false
	local_wi := sample_cosine_hemisphere(u1, u2)
	wi := v3_norm(onb_to_world(onb, local_wi))
	pdf := max_f32(local_wi[2], 0.0) * INV_PI
	if pdf <= 1e-8 do return Vec3{}, Vec3{}, 0.0, false
	return wi, mat.albedo * INV_PI, pdf, true
}

// ---------------------------------------------------------------------------
// BSDF 1: GGX Conductor Microfacet
// ---------------------------------------------------------------------------
eval_ggx_conductor :: proc "contextless" (mat: Material, onb: ONB, wo, wi: Vec3) -> (Vec3, f32) {
	ndotv := v3_dot(onb.n, wo)
	ndotl := v3_dot(onb.n, wi)
	if ndotv <= 1e-5 || ndotl <= 1e-5 do return Vec3{}, 0.0

	h := wo + wi
	hl2 := v3_len_sq(h)
	if hl2 <= 1e-10 do return Vec3{}, 0.0
	h = h * (1.0 / sqrt_f32(hl2))

	ndoth := max_f32(v3_dot(onb.n, h), 0.0)
	vdoth := max_f32(v3_dot(wo, h), 1e-5)

	alpha := max_f32(mat.roughness * mat.roughness, 0.004)
	D := ggx_d(ndoth, alpha)
	G := ggx_g2(ndotv, ndotl, alpha)
	F := fresnel_schlick(vdoth, mat.f0)

	f := F * ((D * G) / max_f32(4.0 * ndotv * ndotl, 1e-7))
	pdf := (D * ndoth) / max_f32(4.0 * vdoth, 1e-7)
	return f, pdf
}

sample_ggx_conductor :: proc "contextless" (mat: Material, onb: ONB, wo: Vec3, u1, u2, u3: f32) -> (Vec3, Vec3, f32, bool) {
	_ = u3
	if v3_dot(onb.n, wo) <= 1e-5 do return Vec3{}, Vec3{}, 0.0, false
	alpha := max_f32(mat.roughness * mat.roughness, 0.004)
	local_h := sample_ggx_half(alpha, u1, u2)
	h := v3_norm(onb_to_world(onb, local_h))
	wi := v3_reflect(-wo, h)
	if v3_dot(onb.n, wi) <= 1e-5 do return Vec3{}, Vec3{}, 0.0, false

	f, pdf := eval_ggx_conductor(mat, onb, wo, wi)
	if pdf <= 1e-7 do return Vec3{}, Vec3{}, 0.0, false
	return wi, f, pdf, true
}

// ---------------------------------------------------------------------------
// BSDF 2: Coated Plastic (Mixture of GGX Clearcoat + Lambertian Substrate)
// Exact mixture PDF ensures unbiased Veach MIS with NEE!
// ---------------------------------------------------------------------------
eval_coated_plastic :: proc "contextless" (mat: Material, onb: ONB, wo, wi: Vec3) -> (Vec3, f32) {
	ndotv := v3_dot(onb.n, wo)
	ndotl := v3_dot(onb.n, wi)
	if ndotv <= 1e-5 || ndotl <= 1e-5 do return Vec3{}, 0.0

	// Diffuse substrate attenuated by clearcoat Fresnel
	f_diff := mat.albedo * INV_PI
	pdf_diff := ndotl * INV_PI

	h := wo + wi
	hl2 := v3_len_sq(h)
	f_spec := Vec3{}
	pdf_spec: f32 = 0.0
	if hl2 > 1e-10 {
		h = h * (1.0 / sqrt_f32(hl2))
		ndoth := max_f32(v3_dot(onb.n, h), 0.0)
		vdoth := max_f32(v3_dot(wo, h), 1e-5)
		alpha := max_f32(mat.roughness * mat.roughness, 0.005)
		D := ggx_d(ndoth, alpha)
		G := ggx_g2(ndotv, ndotl, alpha)
		F := fresnel_schlick(vdoth, mat.f0)
		f_spec = F * ((D * G) / max_f32(4.0 * ndotv * ndotl, 1e-7))
		pdf_spec = (D * ndoth) / max_f32(4.0 * vdoth, 1e-7)
		f_diff = f_diff * (Vec3{1, 1, 1} - F)
	}

	ps := mat.spec_prob
	return f_diff + f_spec, ps * pdf_spec + (1.0 - ps) * pdf_diff
}

sample_coated_plastic :: proc "contextless" (mat: Material, onb: ONB, wo: Vec3, u1, u2, u3: f32) -> (Vec3, Vec3, f32, bool) {
	if v3_dot(onb.n, wo) <= 1e-5 do return Vec3{}, Vec3{}, 0.0, false
	wi: Vec3
	if u3 < mat.spec_prob {
		alpha := max_f32(mat.roughness * mat.roughness, 0.005)
		local_h := sample_ggx_half(alpha, u1, u2)
		h := v3_norm(onb_to_world(onb, local_h))
		wi = v3_reflect(-wo, h)
	} else {
		local_wi := sample_cosine_hemisphere(u1, u2)
		wi = v3_norm(onb_to_world(onb, local_wi))
	}
	if v3_dot(onb.n, wi) <= 1e-5 do return Vec3{}, Vec3{}, 0.0, false
	f, pdf := eval_coated_plastic(mat, onb, wo, wi)
	if pdf <= 1e-7 do return Vec3{}, Vec3{}, 0.0, false
	return wi, f, pdf, true
}

eval_emissive_dummy :: proc "contextless" (mat: Material, onb: ONB, wo, wi: Vec3) -> (Vec3, f32) {
	_ = mat; _ = onb; _ = wo; _ = wi
	return Vec3{}, 0.0
}

sample_emissive_dummy :: proc "contextless" (mat: Material, onb: ONB, wo: Vec3, u1, u2, u3: f32) -> (Vec3, Vec3, f32, bool) {
	_ = mat; _ = onb; _ = wo; _ = u1; _ = u2; _ = u3
	return Vec3{}, Vec3{}, 0.0, false
}

BsdfDispatch :: struct {
	eval_fns:   [4]BsdfEvalProc,
	sample_fns: [4]BsdfSampleProc,
}

make_bsdf_dispatch :: proc "contextless" () -> BsdfDispatch {
	return BsdfDispatch{
		eval_fns = [4]BsdfEvalProc{
			eval_lambertian,
			eval_ggx_conductor,
			eval_coated_plastic,
			eval_emissive_dummy,
		},
		sample_fns = [4]BsdfSampleProc{
			sample_lambertian,
			sample_ggx_conductor,
			sample_coated_plastic,
			sample_emissive_dummy,
		},
	}
}
