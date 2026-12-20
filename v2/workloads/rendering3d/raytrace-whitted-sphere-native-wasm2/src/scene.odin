package main

MatKind :: enum {
	Diffuse,
	Mirror,
	Dielectric,
}

Sphere :: struct {
	center:     Vec3,
	radius:     f64,
	kind:       MatKind,
	albedo:     Vec3,
	ior:        f64,
	refl:       f64,
	shininess:  int,
}

Light :: struct {
	pos:   Vec3,
	color: Vec3,
}

MAX_SPHERES :: 8
MAX_LIGHTS :: 2

Scene :: struct {
	spheres:     [MAX_SPHERES]Sphere,
	num_spheres: int,
	lights:      [MAX_LIGHTS]Light,
	num_lights:  int,
	plane_y:     f64,
}

init_whitted_scene :: proc "contextless" (s: ^Scene) {
	s.plane_y = -0.80
	s.num_spheres = 6

	// 0: Hero clear crown-glass sphere
	s.spheres[0] = Sphere{
		center    = Vec3{0.0, 0.25, 0.0},
		radius    = 1.05,
		kind      = .Dielectric,
		albedo    = Vec3{0.94, 0.98, 0.99},
		ior       = 1.52,
		refl      = 1.0,
		shininess = 64,
	}
	// 1: Left amber glass sphere
	s.spheres[1] = Sphere{
		center    = Vec3{-1.65, -0.05, 0.70},
		radius    = 0.75,
		kind      = .Dielectric,
		albedo    = Vec3{0.98, 0.78, 0.42},
		ior       = 1.46,
		refl      = 1.0,
		shininess = 64,
	}
	// 2: Right brushed chrome mirror sphere
	s.spheres[2] = Sphere{
		center    = Vec3{1.65, 0.15, 0.65},
		radius    = 0.95,
		kind      = .Mirror,
		albedo    = Vec3{0.85, 0.88, 0.92},
		ior       = 1.0,
		refl      = 0.86,
		shininess = 96,
	}
	// 3: Back copper metallic sphere
	s.spheres[3] = Sphere{
		center    = Vec3{0.20, 0.20, 2.35},
		radius    = 1.0,
		kind      = .Mirror,
		albedo    = Vec3{0.92, 0.56, 0.36},
		ior       = 1.0,
		refl      = 0.74,
		shininess = 48,
	}
	// 4: Foreground matte cobalt sphere
	s.spheres[4] = Sphere{
		center    = Vec3{-0.82, -0.45, -1.12},
		radius    = 0.35,
		kind      = .Diffuse,
		albedo    = Vec3{0.18, 0.42, 0.86},
		ior       = 1.0,
		refl      = 0.08,
		shininess = 24,
	}
	// 5: Foreground matte crimson sphere
	s.spheres[5] = Sphere{
		center    = Vec3{0.88, -0.48, -1.02},
		radius    = 0.32,
		kind      = .Diffuse,
		albedo    = Vec3{0.86, 0.20, 0.24},
		ior       = 1.0,
		refl      = 0.08,
		shininess = 24,
	}

	s.num_lights = 2
	s.lights[0] = Light{
		pos   = Vec3{4.2, 5.8, -3.5},
		color = Vec3{1.05, 0.98, 0.90},
	}
	s.lights[1] = Light{
		pos   = Vec3{-4.8, 3.9, -2.6},
		color = Vec3{0.42, 0.55, 0.85},
	}
}
