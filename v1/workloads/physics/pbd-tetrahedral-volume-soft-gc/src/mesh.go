package main

const (
	maxVerts = 256
	maxTets  = 512
	maxEdges = 1536
)

type Vec3 struct {
	x, y, z float32
}

func vAdd(a, b Vec3) Vec3 { return Vec3{a.x + b.x, a.y + b.y, a.z + b.z} }
func vSub(a, b Vec3) Vec3 { return Vec3{a.x - b.x, a.y - b.y, a.z - b.z} }
func vScale(a Vec3, s float32) Vec3 { return Vec3{a.x * s, a.y * s, a.z * s} }
func vDot(a, b Vec3) float32 { return a.x*b.x + a.y*b.y + a.z*b.z }
func vCross(a, b Vec3) Vec3 {
	return Vec3{
		a.y*b.z - a.z*b.y,
		a.z*b.x - a.x*b.z,
		a.x*b.y - a.y*b.x,
	}
}

type TetMesh struct {
	numVerts int
	numTets  int
	numEdges int

	pos     [maxVerts]Vec3
	prevPos [maxVerts]Vec3
	vel     [maxVerts]Vec3
	invMass [maxVerts]float32

	tetIdx     [maxTets][4]int32
	restVol6   [maxTets]float32
	invRestVol [maxTets]float32
	lambdaVol  [maxTets]float32

	edgeA      [maxEdges]int32
	edgeB      [maxEdges]int32
	restLen    [maxEdges]float32
	lambdaEdge [maxEdges]float32

	gravityY    float32
	edgeComp    float32
	volComp     float32
	floorY      float32
	ceilActive  bool
	ceilY       float32
	friction    float32
	damping     float32
}

func (m *TetMesh) reset() {
	m.numVerts = 0
	m.numTets = 0
	m.numEdges = 0
	m.gravityY = -9.81
	m.edgeComp = 0.0025
	m.volComp = 0.00001
	m.floorY = 0.0
	m.ceilActive = false
	m.ceilY = 10.0
	m.friction = 0.45
	m.damping = 0.02
}

func (m *TetMesh) addVert(x, y, z, mass float32) int32 {
	if m.numVerts >= maxVerts {
		return -1
	}
	id := int32(m.numVerts)
	m.numVerts++
	m.pos[id] = Vec3{x, y, z}
	m.prevPos[id] = Vec3{x, y, z}
	m.vel[id] = Vec3{0, 0, 0}
	if mass <= 0 {
		m.invMass[id] = 0
	} else {
		m.invMass[id] = 1.0 / mass
	}
	return id
}

func (m *TetMesh) signedVol6(i0, i1, i2, i3 int32) float32 {
	e1 := vSub(m.pos[i1], m.pos[i0])
	e2 := vSub(m.pos[i2], m.pos[i0])
	e3 := vSub(m.pos[i3], m.pos[i0])
	return vDot(vCross(e1, e2), e3)
}

func (m *TetMesh) addEdgeUnique(a, b int32) {
	if a == b || m.numEdges >= maxEdges {
		return
	}
	if a > b {
		a, b = b, a
	}
	for i := 0; i < m.numEdges; i++ {
		if m.edgeA[i] == a && m.edgeB[i] == b {
			return
		}
	}
	d := vSub(m.pos[b], m.pos[a])
	l2 := vDot(d, d)
	if l2 < 1e-10 {
		return
	}
	// Fast Newton-refined sqrt via float64 math
	idx := m.numEdges
	m.numEdges++
	m.edgeA[idx] = a
	m.edgeB[idx] = b
	m.restLen[idx] = sqrt32(l2)
	m.lambdaEdge[idx] = 0
}

func (m *TetMesh) addTet(i0, i1, i2, i3 int32) {
	if m.numTets >= maxTets {
		return
	}
	v6 := m.signedVol6(i0, i1, i2, i3)
	if v6 < 0 {
		// Swap i2, i3 to guarantee positive orientation
		i2, i3 = i3, i2
		v6 = -v6
	}
	if v6 < 1e-9 {
		return
	}
	t := m.numTets
	m.numTets++
	m.tetIdx[t] = [4]int32{i0, i1, i2, i3}
	m.restVol6[t] = v6
	m.invRestVol[t] = 6.0 / v6
	m.lambdaVol[t] = 0

	m.addEdgeUnique(i0, i1)
	m.addEdgeUnique(i0, i2)
	m.addEdgeUnique(i0, i3)
	m.addEdgeUnique(i1, i2)
	m.addEdgeUnique(i1, i3)
	m.addEdgeUnique(i2, i3)
}

// buildTetBlock generates a watertight 5-tetrahedra-per-cell 3D grid mesh with alternating parity.
func (m *TetMesh) buildTetBlock(nx, ny, nz int, ox, oy, oz, spacing, nodeMass float32) {
	vid := func(ix, iy, iz int) int32 {
		return int32((ix*ny+iy)*nz + iz)
	}
	for ix := 0; ix < nx; ix++ {
		for iy := 0; iy < ny; iy++ {
			for iz := 0; iz < nz; iz++ {
				m.addVert(
					ox+float32(ix)*spacing,
					oy+float32(iy)*spacing,
					oz+float32(iz)*spacing,
					nodeMass,
				)
			}
		}
	}

	for ix := 0; ix < nx-1; ix++ {
		for iy := 0; iy < ny-1; iy++ {
			for iz := 0; iz < nz-1; iz++ {
				p000 := vid(ix, iy, iz)
				p100 := vid(ix+1, iy, iz)
				p010 := vid(ix, iy+1, iz)
				p110 := vid(ix+1, iy+1, iz)
				p001 := vid(ix, iy, iz+1)
				p101 := vid(ix+1, iy, iz+1)
				p011 := vid(ix, iy+1, iz+1)
				p111 := vid(ix+1, iy+1, iz+1)

				if ((ix + iy + iz) & 1) == 0 {
					m.addTet(p000, p100, p110, p101)
					m.addTet(p000, p110, p010, p011)
					m.addTet(p000, p001, p101, p011)
					m.addTet(p111, p110, p101, p011)
					m.addTet(p000, p110, p101, p011)
				} else {
					m.addTet(p100, p110, p010, p111)
					m.addTet(p000, p100, p010, p001)
					m.addTet(p100, p001, p101, p111)
					m.addTet(p010, p011, p001, p111)
					m.addTet(p100, p010, p001, p111)
				}
			}
		}
	}
}

func (m *TetMesh) totalSignedVolume() float32 {
	var sum float32
	for t := 0; t < m.numTets; t++ {
		idx := m.tetIdx[t]
		sum += m.signedVol6(idx[0], idx[1], idx[2], idx[3])
	}
	return sum / 6.0
}

func (m *TetMesh) totalRestVolume() float32 {
	var sum float32
	for t := 0; t < m.numTets; t++ {
		sum += m.restVol6[t]
	}
	return sum / 6.0
}
