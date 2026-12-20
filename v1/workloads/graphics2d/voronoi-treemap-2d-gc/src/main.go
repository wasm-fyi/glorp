package main

import (
	"encoding/binary"
	"math"
)

var gWS TreemapWorkspace

func hashQuantized(h uint64, v float64) uint64 {
	q := uint64(int64(math.Round(v * 256.0)))
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], q)
	for i := 0; i < 8; i++ {
		h ^= uint64(buf[i])
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gWS.buildHierarchy()

	// Root domain: regular 16-sided convex polygon of radius 500 centered at (500, 500)
	rootPoly := makeRegularPolygon(500.0, 500.0, 500.0, 16)
	rootArea, rootCent := polyAreaAndCentroid(&rootPoly)
	gWS.Nodes[0].Cell = rootPoly
	gWS.Nodes[0].ActualArea = rootArea
	gWS.Nodes[0].Centroid = rootCent

	rootErr := gWS.layoutChildren(0, 36)

	h := uint64(14695981039346656037)
	h = hashQuantized(h, rootErr)
	h = hashQuantized(h, float64(gWS.NodeCount))

	leafAreaSum := 0.0
	for i := 0; i < gWS.NodeCount; i++ {
		nd := &gWS.Nodes[i]
		h = hashQuantized(h, float64(nd.ID))
		h = hashQuantized(h, float64(nd.Cell.N))
		h = hashQuantized(h, nd.ActualArea)
		h = hashQuantized(h, nd.Centroid.X)
		h = hashQuantized(h, nd.Centroid.Y)
		h = hashQuantized(h, nd.Weight)
		for v := 0; v < nd.Cell.N; v++ {
			h = hashQuantized(h, nd.Cell.V[v].X)
			h = hashQuantized(h, nd.Cell.V[v].Y)
		}
		if nd.ChildCount == 0 {
			leafAreaSum += nd.ActualArea
		}
	}
	// Area conservation checksum
	h = hashQuantized(h, leafAreaSum)
	return h
}

func main() {}
