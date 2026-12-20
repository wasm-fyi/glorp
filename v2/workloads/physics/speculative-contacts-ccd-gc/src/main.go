package main

import (
	"encoding/binary"
	"hash/crc32"
	"hash/fnv"
	"math"
)

var (
	gWorld   PhysicsWorld
	gOutBuf  [MaxBodies * 40]byte
)

// selfCheck verifies that a 240 m/s projectile does NOT tunnel through a 0.05 m thin wall
// during a 1/60s step (where linear displacement is 4.0 m = 80x wall thickness).
func selfCheck() bool {
	gWorld.Reset()
	gWorld.Gravity = Vec3{0, 0, 0}

	// Thin static steel plate centered at x = 2.0, thickness 0.05 (halfExtent.X = 0.025)
	gWorld.AddBox(Vec3{2.0, 2.0, 0}, Vec3{}, Vec3{}, Vec3{0.025, 4.0, 4.0}, 0, 0.5, 0.3)

	// High-speed sphere starting at x = 0.5 moving +X at 240 m/s
	proj := gWorld.AddSphere(Vec3{0.5, 2.0, 0}, Vec3{240.0, 0, 0}, Vec3{0, 12.0, 0}, 0.15, 1.0, 0.5, 0.3)

	dt := float32(1.0 / 60.0)
	for f := 0; f < 10; f++ {
		gWorld.Step(dt, 14)
	}
	// Projectile must remain on the left side of the thin plate (x < 2.0) and rebound (vx < 0)
	if gWorld.Bodies[proj].Pos.X >= 2.0 || gWorld.Bodies[proj].Vel.X >= 0 {
		return false
	}
	if gWorld.TotalCCD == 0 {
		return false
	}
	return true
}

func runHighSpeedVolley() (uint32, uint32) {
	gWorld.Reset()

	// Thin backstop wall & tilted deflector ramp (static)
	gWorld.AddBox(Vec3{6.5, 3.0, 0}, Vec3{}, Vec3{}, Vec3{0.04, 3.0, 4.0}, 0, 0.4, 0.4)
	gWorld.AddBox(Vec3{-4.5, 3.0, 0}, Vec3{}, Vec3{}, Vec3{0.04, 3.0, 4.0}, 0, 0.4, 0.4)
	gWorld.AddBox(Vec3{0, 3.0, -4.0}, Vec3{}, Vec3{}, Vec3{6.0, 3.0, 0.04}, 0, 0.4, 0.4)
	gWorld.AddBox(Vec3{0, 3.0, 4.0}, Vec3{}, Vec3{}, Vec3{6.0, 3.0, 0.04}, 0, 0.4, 0.4)

	// Stack of 10 dynamic thin domino/baffle plates
	for i := 0; i < 10; i++ {
		z := float32(i-5)*0.55 + 0.25
		gWorld.AddBox(Vec3{2.5, 0.65, z}, Vec3{}, Vec3{}, Vec3{0.06, 0.65, 0.22}, 2.5, 0.3, 0.5)
	}

	// Volley of 18 high-speed spinning spheres and boxes (80..220 m/s)
	for i := 0; i < 18; i++ {
		fi := float32(i)
		y := 0.45 + float32(i%4)*0.45
		z := -2.2 + float32(i%6)*0.85
		vx := float32(95.0 + float32(i)*7.5)
		vy := float32(2.0 - float32(i%3)*4.5)
		vz := float32(math.Sin(float64(fi)*1.3)) * 18.0
		omega := Vec3{fi * 2.5, -14.0 + fi*1.7, 9.0}
		if i%2 == 0 {
			gWorld.AddSphere(Vec3{-3.0 + float32(i%3)*0.3, y, z}, Vec3{vx, vy, vz}, omega, 0.16+0.02*float32(i%3), 1.2, 0.6, 0.35)
		} else {
			gWorld.AddBox(Vec3{-3.2 + float32(i%3)*0.25, y + 0.3, z}, Vec3{vx * 0.85, vy, vz}, omega, Vec3{0.18, 0.14, 0.16}, 1.8, 0.45, 0.45)
		}
	}

	dt := float32(1.0 / 60.0)
	for step := 0; step < 90; step++ {
		gWorld.Step(dt, 12)
	}

	pos := 0
	for i := 0; i < gWorld.NBodies; i++ {
		b := &gWorld.Bodies[i]
		vals := [10]float32{
			b.Pos.X, b.Pos.Y, b.Pos.Z,
			b.Vel.X, b.Vel.Y, b.Vel.Z,
			b.Rot.X, b.Rot.Y, b.Rot.Z, b.Rot.W,
		}
		for k := 0; k < 10; k++ {
			binary.LittleEndian.PutUint32(gOutBuf[pos:pos+4], math.Float32bits(vals[k]))
			pos += 4
		}
	}

	h32 := crc32.ChecksumIEEE(gOutBuf[:pos])
	f := fnv.New32a()
	f.Write(gOutBuf[:pos])
	return h32 ^ f.Sum32(), gWorld.TotalCCD
}

//go:wasmexport benchmark
func benchmark() uint32 {
	if !selfCheck() {
		return 0xDEAD0001
	}
	h1, ccd1 := runHighSpeedVolley()
	return h1 ^ (ccd1 * 2654435761)
}

func main() {}
