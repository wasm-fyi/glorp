package main

import "math"

const (
	TileSize   = 24
	GridCols   = 4
	GridRows   = 4
	AtlasW     = TileSize * GridCols // 96
	AtlasH     = TileSize * GridRows // 96
	ZoomSize   = 64
	PxRange    = 4.0
)

type ChannelState struct {
	MinDist SignedDistance
	NearEdge *EdgeSegment
	NearParam float64
}

func evalChannel(ch *ChannelState, e *EdgeSegment, sd SignedDistance, param float64) {
	if sdCloser(sd, ch.MinDist) {
		ch.MinDist = sd
		ch.NearEdge = e
		ch.NearParam = param
	}
}

func clamp01(v float64) float64 {
	if v < 0.0 {
		return 0.0
	}
	if v > 1.0 {
		return 1.0
	}
	return v
}

func clampU8(v float64) byte {
	x := v * 255.0
	if x <= 0.0 {
		return 0
	}
	if x >= 255.0 {
		return 255
	}
	return byte(x + 0.5)
}

func median3(a, b, c float64) float64 {
	if a > b {
		a, b = b, a
	}
	if b > c {
		b = c
	}
	if a > b {
		b = a
	}
	return b
}

func GenerateMSDFTile(shape *GlyphShape, atlas []byte, tileX, tileY int, scratch []float64) {
	// Store normalized [0,1] RGB distances in scratch (TileSize * TileSize * 3)
	invTile := 1.0 / float64(TileSize)
	distScale := float64(TileSize) / PxRange

	for py := 0; py < TileSize; py++ {
		gy := (float64(py) + 0.5) * invTile
		for px := 0; px < TileSize; px++ {
			gx := (float64(px) + 0.5) * invTile
			origin := Vec2{X: gx, Y: gy}

			var rCh, gCh, bCh ChannelState
			rCh.MinDist = SignedDistance{Distance: -1e24, Dot: 1.0}
			gCh.MinDist = SignedDistance{Distance: -1e24, Dot: 1.0}
			bCh.MinDist = SignedDistance{Distance: -1e24, Dot: 1.0}

			for ci := 0; ci < shape.NumContours; ci++ {
				edges := shape.Contours[ci].Edges[:shape.Contours[ci].NumEdges]
				for ei := 0; ei < len(edges); ei++ {
					edge := &edges[ei]
					sd, param := edge.SignedDistance(origin)
					if (edge.Color & ColorRed) != 0 {
						evalChannel(&rCh, edge, sd, param)
					}
					if (edge.Color & ColorGreen) != 0 {
						evalChannel(&gCh, edge, sd, param)
					}
					if (edge.Color & ColorBlue) != 0 {
						evalChannel(&bCh, edge, sd, param)
					}
				}
			}

			if rCh.NearEdge != nil {
				rCh.NearEdge.DistanceToPseudoDistance(&rCh.MinDist, origin, rCh.NearParam)
			}
			if gCh.NearEdge != nil {
				gCh.NearEdge.DistanceToPseudoDistance(&gCh.MinDist, origin, gCh.NearParam)
			}
			if bCh.NearEdge != nil {
				bCh.NearEdge.DistanceToPseudoDistance(&bCh.MinDist, origin, bCh.NearParam)
			}

			rVal := rCh.MinDist.Distance*distScale + 0.5
			gVal := gCh.MinDist.Distance*distScale + 0.5
			bVal := bCh.MinDist.Distance*distScale + 0.5

			sIdx := (py*TileSize + px) * 3
			scratch[sIdx+0] = rVal
			scratch[sIdx+1] = gVal
			scratch[sIdx+2] = bVal
		}
	}

	// Chlumsky median-clash artifact correction pass
	const clashThresh = 0.25
	for py := 0; py < TileSize; py++ {
		for px := 0; px < TileSize; px++ {
			sIdx := (py*TileSize + px) * 3
			r := scratch[sIdx+0]
			g := scratch[sIdx+1]
			b := scratch[sIdx+2]

			hasArtifact := false
			if px+1 < TileSize {
				nIdx := (py*TileSize + (px + 1)) * 3
				clashes := 0
				if math.Abs(r-scratch[nIdx+0]) >= clashThresh && (r-0.5)*(scratch[nIdx+0]-0.5) < 0 {
					clashes++
				}
				if math.Abs(g-scratch[nIdx+1]) >= clashThresh && (g-0.5)*(scratch[nIdx+1]-0.5) < 0 {
					clashes++
				}
				if math.Abs(b-scratch[nIdx+2]) >= clashThresh && (b-0.5)*(scratch[nIdx+2]-0.5) < 0 {
					clashes++
				}
				if clashes >= 2 {
					hasArtifact = true
				}
			}
			if !hasArtifact && py+1 < TileSize {
				nIdx := ((py+1)*TileSize + px) * 3
				clashes := 0
				if math.Abs(r-scratch[nIdx+0]) >= clashThresh && (r-0.5)*(scratch[nIdx+0]-0.5) < 0 {
					clashes++
				}
				if math.Abs(g-scratch[nIdx+1]) >= clashThresh && (g-0.5)*(scratch[nIdx+1]-0.5) < 0 {
					clashes++
				}
				if math.Abs(b-scratch[nIdx+2]) >= clashThresh && (b-0.5)*(scratch[nIdx+2]-0.5) < 0 {
					clashes++
				}
				if clashes >= 2 {
					hasArtifact = true
				}
			}

			if hasArtifact {
				med := median3(r, g, b)
				r, g, b = med, med, med
			}

			ax := tileX*TileSize + px
			ay := tileY*TileSize + py
			aIdx := (ay*AtlasW + ax) * 3
			atlas[aIdx+0] = clampU8(clamp01(r))
			atlas[aIdx+1] = clampU8(clamp01(g))
			atlas[aIdx+2] = clampU8(clamp01(b))
		}
	}
}

func ReconstructZoomedGlyph(atlas []byte, tileX, tileY int, outAlpha []byte) {
	// Bilinear MSDF sample + median(R,G,B) + anti-aliased edge at ZoomSize x ZoomSize
	screenPxRange := PxRange * (float64(ZoomSize) / float64(TileSize))
	for y := 0; y < ZoomSize; y++ {
		v := (float64(y)+0.5)/float64(ZoomSize)*float64(TileSize) - 0.5
		if v < 0 {
			v = 0
		}
		if v > float64(TileSize-1) {
			v = float64(TileSize - 1)
		}
		y0 := int(v)
		y1 := y0 + 1
		if y1 >= TileSize {
			y1 = TileSize - 1
		}
		fy := v - float64(y0)

		for x := 0; x < ZoomSize; x++ {
			u := (float64(x)+0.5)/float64(ZoomSize)*float64(TileSize) - 0.5
			if u < 0 {
				u = 0
			}
			if u > float64(TileSize-1) {
				u = float64(TileSize - 1)
			}
			x0 := int(u)
			x1 := x0 + 1
			if x1 >= TileSize {
				x1 = TileSize - 1
			}
			fx := u - float64(x0)

			i00 := ((tileY*TileSize+y0)*AtlasW + (tileX*TileSize + x0)) * 3
			i10 := ((tileY*TileSize+y0)*AtlasW + (tileX*TileSize + x1)) * 3
			i01 := ((tileY*TileSize+y1)*AtlasW + (tileX*TileSize + x0)) * 3
			i11 := ((tileY*TileSize+y1)*AtlasW + (tileX*TileSize + x1)) * 3

			var ch [3]float64
			for c := 0; c < 3; c++ {
				v00 := float64(atlas[i00+c]) / 255.0
				v10 := float64(atlas[i10+c]) / 255.0
				v01 := float64(atlas[i01+c]) / 255.0
				v11 := float64(atlas[i11+c]) / 255.0
				top := v00 + (v10-v00)*fx
				bot := v01 + (v11-v01)*fx
				ch[c] = top + (bot-top)*fy
			}

			sd := median3(ch[0], ch[1], ch[2]) - 0.5
			cov := clamp01(sd*screenPxRange + 0.5)
			outAlpha[y*ZoomSize+x] = clampU8(cov)
		}
	}
}
