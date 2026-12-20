package main

import "core:math"
import "core:simd"

PI :: f64(3.14159265358979323846)
TAU :: f64(6.28318530717958647692)

pure_sin :: proc "contextless" (x_in: f64) -> f64 {
	x := x_in
	k := math.floor(x / TAU + 0.5)
	x -= k * TAU
	if x > PI * 0.5 { x = PI - x } else if x < -PI * 0.5 { x = -PI - x }
	x2 := x * x
	return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))))
}

pure_cos :: proc "contextless" (x: f64) -> f64 {
	return pure_sin(x + PI * 0.5)
}

NX :: 64
NY :: 64
NCELLS :: NX * NY
DX :: f32(12.0) // 12 meters per DEM cell (768m x 768m basin)
GRAV :: f32(9.81)
RHO_SNOW :: f32(300.0)

f32x4 :: simd.f32x4
i32x4 :: simd.i32x4

DemTerrain :: struct {
	z:     [NCELLS]f32, // elevation (m)
	dzdx:  [NCELLS]f32,
	dzdy:  [NCELLS]f32,
	cos_t: [NCELLS]f32, // cos(slope angle)
	curv:  [NCELLS]f32, // local streamline curvature proxy
}

// Builds a realistic alpine release slope -> parabolic chute -> flat runout fan with moraine berm
dem_build :: proc "contextless" (dem: ^DemTerrain, has_deflector: bool) {
	for y in 0 ..< NY {
		ym := f32(y) * DX
		for x in 0 ..< NX {
			xm := f32(x) * DX
			idx := y * NX + x

			// Longitudinal slope profile: steep 36-deg upper headwall transitioning to flat valley floor
			s := xm / (f32(NX - 1) * DX)
			base_z: f32
			if s < 0.55 {
				// Steep release + chute
				u := 0.55 - s
				base_z = 380.0 * u * u + 210.0 * u
			} else {
				// Gentle runout apron
				u := s - 0.55
				base_z = 8.0 * (1.0 - u)
			}

			// Lateral parabolic gully confinement that widens into a runout fan downslope
			yc := f32(NY) * 0.5 * DX
			dy := (ym - yc)
			width := 90.0 + 220.0 * s
			gully := 45.0 * (dy * dy) / (width * width)

			// Gentle natural micro-relief undulation
			ridge := 3.5 * f32(pure_sin(f64(xm * 0.025))) * f32(pure_cos(f64(ym * 0.03)))

			// Optional avalanche deflection dam / moraine berm in runout zone
			berm: f32 = 0.0
			if has_deflector && s > 0.62 && s < 0.72 {
				d_berm := (ym - (yc - 35.0))
				if d_berm > -55.0 && d_berm < 55.0 {
					berm = 14.0 * (1.0 - (d_berm * d_berm) / (55.0 * 55.0))
				}
			}

			dem.z[idx] = base_z + gully + ridge + berm
		}
	}

	inv_2dx := f32(0.5) / DX
	inv_dx2 := f32(1.0) / (DX * DX)
	for y in 0 ..< NY {
		ym1 := y > 0 ? y - 1 : 0
		yp1 := y + 1 < NY ? y + 1 : NY - 1
		for x in 0 ..< NX {
			xm1 := x > 0 ? x - 1 : 0
			xp1 := x + 1 < NX ? x + 1 : NX - 1
			idx := y * NX + x

			sx := (dem.z[y * NX + xp1] - dem.z[y * NX + xm1]) * inv_2dx
			sy := (dem.z[yp1 * NX + x] - dem.z[ym1 * NX + x]) * inv_2dx
			dem.dzdx[idx] = sx
			dem.dzdy[idx] = sy
			grad2 := sx * sx + sy * sy
			dem.cos_t[idx] = 1.0 / f32(math.sqrt(f64(1.0 + grad2)))

			// Concave curvature boosts normal stress via centripetal term
			d2x := (dem.z[y * NX + xp1] - 2.0 * dem.z[idx] + dem.z[y * NX + xm1]) * inv_dx2
			d2y := (dem.z[yp1 * NX + x] - 2.0 * dem.z[idx] + dem.z[ym1 * NX + x]) * inv_dx2
			dem.curv[idx] = d2x + d2y
		}
	}
}
