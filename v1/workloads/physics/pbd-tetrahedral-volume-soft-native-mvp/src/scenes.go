package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

func hashMeshState(m *TetMesh, seed uint64) uint64 {
	h := fnv.New64a()
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], seed)
	h.Write(buf[:])

	for i := 0; i < m.numVerts; i++ {
		qx := int32(math.Round(float64(m.pos[i].x) * 8192.0))
		qy := int32(math.Round(float64(m.pos[i].y) * 8192.0))
		qz := int32(math.Round(float64(m.pos[i].z) * 8192.0))
		binary.LittleEndian.PutUint32(buf[0:4], uint32(qx))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(qy))
		h.Write(buf[:])
		binary.LittleEndian.PutUint32(buf[0:4], uint32(qz))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(i))
		h.Write(buf[:])
	}
	return h.Sum64()
}

// Scene 1: Squishy 4x4x4 tetrahedral cube slammed onto floor at -5 m/s.
func runSceneSquashDrop(m *TetMesh, seed uint64) uint64 {
	m.reset()
	m.edgeComp = 0.004
	m.volComp = 0.000005
	m.buildTetBlock(4, 4, 4, -0.375, 0.90, -0.375, 0.25, 0.10)
	vRest := m.totalRestVolume()

	for i := 0; i < m.numVerts; i++ {
		m.vel[i] = Vec3{0.4, -5.0, -0.2}
	}

	for frame := 0; frame < 90; frame++ {
		m.stepXPBD(1.0/60.0, 6, 3)
	}

	vNow := m.totalSignedVolume()
	ratio := vNow / vRest
	if ratio < 0.94 || ratio > 1.06 {
		return 0xDEAD1001
	}
	return hashMeshState(m, seed)
}

// Scene 2: 5x3x5 soft block crushed between floor and descending rigid plate to 48% height,
// verifying incompressible Poisson lateral expansion and volume preservation.
func runScenePlateCompression(m *TetMesh, seed uint64) uint64 {
	m.reset()
	m.edgeComp = 0.008
	m.volComp = 0.000002
	m.buildTetBlock(5, 3, 5, -0.50, 0.01, -0.50, 0.25, 0.08)
	vRest := m.totalRestVolume()

	m.ceilActive = true
	for frame := 0; frame < 100; frame++ {
		if frame < 60 {
			m.ceilY = 0.51 - float32(frame)*(0.26/60.0)
		} else {
			m.ceilY = 0.25 + float32(frame-60)*(0.35/40.0)
		}
		m.stepXPBD(1.0/60.0, 6, 4)
		if frame == 59 {
			vSquash := m.totalSignedVolume()
			ratio := vSquash / vRest
			if ratio < 0.92 || ratio > 1.08 {
				return 0xDEAD2001
			}
			// Check lateral Poisson expansion at peak compression
			var maxX float32
			for i := 0; i < m.numVerts; i++ {
				if m.pos[i].x > maxX {
					maxX = m.pos[i].x
				}
			}
			if maxX <= 0.52 {
				return 0xDEAD2002
			}
		}
	}

	return hashMeshState(m, seed)
}

// Scene 3: 7x3x3 soft bar clamped on one end and twisted+stretched on the other.
func runSceneTwistStretch(m *TetMesh, seed uint64) uint64 {
	m.reset()
	m.edgeComp = 0.003
	m.volComp = 0.000005
	m.buildTetBlock(7, 3, 3, 0.0, 0.8, -0.25, 0.25, 0.09)
	vRest := m.totalRestVolume()

	// Clamp ix == 0 and drive ix == 6 kinematically in twist + stretch
	for ix := 0; ix < 7; ix++ {
		if ix == 0 || ix == 6 {
			for iy := 0; iy < 3; iy++ {
				for iz := 0; iz < 3; iz++ {
					id := (ix*3+iy)*3 + iz
					m.invMass[id] = 0
				}
			}
		}
	}

	for frame := 0; frame < 80; frame++ {
		ang := float32(frame) * (1.25 / 80.0)
		c := float32(math.Cos(float64(ang)))
		s := float32(math.Sin(float64(ang)))
		stretch := float32(frame) * (0.25 / 80.0)
		cy, cz := float32(1.05), float32(0.0)
		for iy := 0; iy < 3; iy++ {
			for iz := 0; iz < 3; iz++ {
				id := (6*3+iy)*3 + iz
				dy := float32(iy)*0.25 - 0.25
				dz := float32(iz)*0.25 - 0.25
				m.pos[id] = Vec3{
					1.50 + stretch,
					cy + c*dy - s*dz,
					cz + s*dy + c*dz,
				}
			}
		}
		m.stepXPBD(1.0/60.0, 5, 3)
	}

	vNow := m.totalSignedVolume()
	ratio := vNow / vRest
	if ratio < 0.90 || ratio > 1.12 {
		return 0xDEAD3001
	}
	return hashMeshState(m, seed)
}
