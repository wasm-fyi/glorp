package main

MAX_BODIES :: 32

Body :: struct {
	x, y, z:    f64,
	vx, vy, vz: f64,
	ax, ay, az: f64,
	mass:       f64,
}

Invariants :: struct {
	kinetic:    f64,
	potential:  f64,
	total_e:    f64,
	lx, ly, lz: f64,
	px, py, pz: f64,
}

NBodySystem :: struct {
	bodies:    [MAX_BODIES]Body,
	count:     u32,
	G:         f64,
	softening: f64,
}

system_init :: proc "contextless" (sys: ^NBodySystem, g: f64, eps: f64) {
	sys.count = 0
	sys.G = g
	sys.softening = eps
}

system_add_body :: proc "contextless" (sys: ^NBodySystem, x, y, z, vx, vy, vz, mass: f64) {
	if sys.count >= MAX_BODIES do return
	sys.bodies[sys.count] = Body {
		x = x, y = y, z = z,
		vx = vx, vy = vy, vz = vz,
		ax = 0, ay = 0, az = 0,
		mass = mass,
	}
	sys.count += 1
}

system_compute_accel :: proc "contextless" (sys: ^NBodySystem) {
	n := sys.count
	eps2 := sys.softening * sys.softening
	G := sys.G

	for i: u32 = 0; i < n; i += 1 {
		sys.bodies[i].ax = 0.0
		sys.bodies[i].ay = 0.0
		sys.bodies[i].az = 0.0
	}

	for i: u32 = 0; i < n; i += 1 {
		bi := &sys.bodies[i]
		for j: u32 = i + 1; j < n; j += 1 {
			bj := &sys.bodies[j]
			dx := bj.x - bi.x
			dy := bj.y - bi.y
			dz := bj.z - bi.z
			r2 := dx * dx + dy * dy + dz * dz + eps2
			inv_r := 1.0 / sqrt_d(r2)
			inv_r3 := inv_r * inv_r * inv_r
			s := G * inv_r3

			si := s * bj.mass
			sj := s * bi.mass

			bi.ax += dx * si
			bi.ay += dy * si
			bi.az += dz * si

			bj.ax -= dx * sj
			bj.ay -= dy * sj
			bj.az -= dz * sj
		}
	}
}

system_invariants :: proc "contextless" (sys: ^NBodySystem) -> Invariants {
	inv: Invariants
	n := sys.count
	eps2 := sys.softening * sys.softening
	G := sys.G

	for i: u32 = 0; i < n; i += 1 {
		b := &sys.bodies[i]
		v2 := b.vx * b.vx + b.vy * b.vy + b.vz * b.vz
		inv.kinetic += 0.5 * b.mass * v2
		inv.px += b.mass * b.vx
		inv.py += b.mass * b.vy
		inv.pz += b.mass * b.vz
		inv.lx += b.mass * (b.y * b.vz - b.z * b.vy)
		inv.ly += b.mass * (b.z * b.vx - b.x * b.vz)
		inv.lz += b.mass * (b.x * b.vy - b.y * b.vx)

		for j: u32 = i + 1; j < n; j += 1 {
			bj := &sys.bodies[j]
			dx := bj.x - b.x
			dy := bj.y - b.y
			dz := bj.z - b.z
			r := sqrt_d(dx * dx + dy * dy + dz * dz + eps2)
			inv.potential -= G * b.mass * bj.mass / r
		}
	}
	inv.total_e = inv.kinetic + inv.potential
	return inv
}

// 2nd-order Velocity Verlet baseline for order-of-accuracy KAT comparison
step_verlet_2nd :: proc "contextless" (sys: ^NBodySystem, dt: f64) {
	n := sys.count
	half := 0.5 * dt
	system_compute_accel(sys)
	for i: u32 = 0; i < n; i += 1 {
		b := &sys.bodies[i]
		b.vx += b.ax * half
		b.vy += b.ay * half
		b.vz += b.az * half
		b.x += b.vx * dt
		b.y += b.vy * dt
		b.z += b.vz * dt
	}
	system_compute_accel(sys)
	for i: u32 = 0; i < n; i += 1 {
		b := &sys.bodies[i]
		b.vx += b.ax * half
		b.vy += b.ay * half
		b.vz += b.az * half
	}
}
