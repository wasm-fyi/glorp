package main

MAX_BODIES :: 48

ShapeKind :: enum u8 {
	Sphere = 0,
	Box    = 1,
}

RigidBody :: struct {
	pos:               Vec3,
	prev_pos:          Vec3,
	vel:               Vec3,
	rot:               Quat,
	prev_rot:          Quat,
	omega:             Vec3,
	inv_mass:          f32,
	inv_inertia_local: Vec3,
	half_extents:      Vec3,
	radius:            f32,
	friction:          f32,
	restitution:       f32,
	shape:             ShapeKind,
	aabb_min:          Vec3,
	aabb_max:          Vec3,
}

// Compute generalized inverse mass w = 1/m + (r x n)^T * I_world^-1 * (r x n)
body_generalized_inv_mass :: proc "contextless" (b: ^RigidBody, r_world, dir: Vec3) -> f32 {
	if b.inv_mass == 0 {
		return 0
	}
	rxn := v3_cross(r_world, dir)
	rxn_local := quat_inv_rotate_vec(b.rot, rxn)
	ang := rxn_local[0]*rxn_local[0]*b.inv_inertia_local[0] +
	       rxn_local[1]*rxn_local[1]*b.inv_inertia_local[1] +
	       rxn_local[2]*rxn_local[2]*b.inv_inertia_local[2]
	return b.inv_mass + ang
}

// Compute purely angular generalized inverse mass for orientation/hinge constraints
body_angular_inv_mass :: proc "contextless" (b: ^RigidBody, axis_world: Vec3) -> f32 {
	if b.inv_mass == 0 {
		return 0
	}
	ax_local := quat_inv_rotate_vec(b.rot, axis_world)
	return ax_local[0]*ax_local[0]*b.inv_inertia_local[0] +
	       ax_local[1]*ax_local[1]*b.inv_inertia_local[1] +
	       ax_local[2]*ax_local[2]*b.inv_inertia_local[2]
}

// Apply positional impulse p (pointing along correction direction) at world offset r_world
body_apply_pos_corr :: proc "contextless" (b: ^RigidBody, p, r_world: Vec3, sign: f32) {
	if b.inv_mass == 0 {
		return
	}
	sp := p * sign
	b.pos += sp * b.inv_mass
	tau := v3_cross(r_world, sp)
	tau_local := quat_inv_rotate_vec(b.rot, tau)
	domega_local := Vec3{
		tau_local[0] * b.inv_inertia_local[0],
		tau_local[1] * b.inv_inertia_local[1],
		tau_local[2] * b.inv_inertia_local[2],
	}
	domega_world := quat_rotate_vec(b.rot, domega_local)
	dq := Quat{0.5 * domega_world[0], 0.5 * domega_world[1], 0.5 * domega_world[2], 0}
	b.rot = quat_norm(b.rot + quat_mul(dq, b.rot))
}

// Apply pure angular impulse vector tau_world (in N*m*s^2 positional units)
body_apply_ang_corr :: proc "contextless" (b: ^RigidBody, tau_world: Vec3, sign: f32) {
	if b.inv_mass == 0 {
		return
	}
	tau_local := quat_inv_rotate_vec(b.rot, tau_world * sign)
	domega_local := Vec3{
		tau_local[0] * b.inv_inertia_local[0],
		tau_local[1] * b.inv_inertia_local[1],
		tau_local[2] * b.inv_inertia_local[2],
	}
	domega_world := quat_rotate_vec(b.rot, domega_local)
	dq := Quat{0.5 * domega_world[0], 0.5 * domega_world[1], 0.5 * domega_world[2], 0}
	b.rot = quat_norm(b.rot + quat_mul(dq, b.rot))
}

body_update_aabb :: proc "contextless" (b: ^RigidBody, margin: f32) {
	if b.shape == .Sphere {
		r := b.radius + margin
		b.aabb_min = b.pos - Vec3{r, r, r}
		b.aabb_max = b.pos + Vec3{r, r, r}
	} else {
		m := quat_to_mat3(b.rot)
		h := b.half_extents
		ext := Vec3{
			absf(m[0])*h[0] + absf(m[1])*h[1] + absf(m[2])*h[2] + margin,
			absf(m[3])*h[0] + absf(m[4])*h[1] + absf(m[5])*h[2] + margin,
			absf(m[6])*h[0] + absf(m[7])*h[1] + absf(m[8])*h[2] + margin,
		}
		b.aabb_min = b.pos - ext
		b.aabb_max = b.pos + ext
	}
}
