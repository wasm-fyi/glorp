package main

import "math"

func (c *NVGcontext) emitVert(x, y, u, v float32) {
	c.Verts = append(c.Verts, NVGvertex{X: x, Y: y, U: u, V: v})
}

func chooseBevel(bevel bool, p0, p1 NVGpoint, w float32) (x0, y0, x1, y1 float32) {
	if bevel {
		x0 = p1.X + p0.DY*w
		y0 = p1.Y - p0.DX*w
		x1 = p1.X + p1.DY*w
		y1 = p1.Y - p1.DX*w
	} else {
		x0 = p1.X + p1.DMX*w
		y0 = p1.Y + p1.DMY*w
		x1 = p1.X + p1.DMX*w
		y1 = p1.Y + p1.DMY*w
	}
	return
}

func (c *NVGcontext) bevelJoin(p0, p1 NVGpoint, lw, rw, lu, ru float32) {
	dlx0 := p0.DY
	dly0 := -p0.DX
	dlx1 := p1.DY
	dly1 := -p1.DX

	if (p1.Flags & PtLeft) != 0 {
		lx0, ly0, lx1, ly1 := chooseBevel((p1.Flags&PrInnerBevel) != 0, p0, p1, lw)
		c.emitVert(lx0, ly0, lu, 1.0)
		c.emitVert(p1.X-dlx0*rw, p1.Y-dly0*rw, ru, 1.0)

		if (p1.Flags & PtBevel) != 0 {
			c.emitVert(lx0, ly0, lu, 1.0)
			c.emitVert(p1.X-dlx0*rw, p1.Y-dly0*rw, ru, 1.0)
			c.emitVert(lx1, ly1, lu, 1.0)
			c.emitVert(p1.X-dlx1*rw, p1.Y-dly1*rw, ru, 1.0)
		} else {
			rx0 := p1.X - p1.DMX*rw
			ry0 := p1.Y - p1.DMY*rw
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
			c.emitVert(p1.X-dlx0*rw, p1.Y-dly0*rw, ru, 1.0)
			c.emitVert(rx0, ry0, ru, 1.0)
			c.emitVert(rx0, ry0, ru, 1.0)
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
			c.emitVert(p1.X-dlx1*rw, p1.Y-dly1*rw, ru, 1.0)
		}

		c.emitVert(lx1, ly1, lu, 1.0)
		c.emitVert(p1.X-dlx1*rw, p1.Y-dly1*rw, ru, 1.0)
	} else {
		rx0, ry0, rx1, ry1 := chooseBevel((p1.Flags&PrInnerBevel) != 0, p0, p1, -rw)
		c.emitVert(p1.X+dlx0*lw, p1.Y+dly0*lw, lu, 1.0)
		c.emitVert(rx0, ry0, ru, 1.0)

		if (p1.Flags & PtBevel) != 0 {
			c.emitVert(p1.X+dlx0*lw, p1.Y+dly0*lw, lu, 1.0)
			c.emitVert(rx0, ry0, ru, 1.0)
			c.emitVert(p1.X+dlx1*lw, p1.Y+dly1*lw, lu, 1.0)
			c.emitVert(rx1, ry1, ru, 1.0)
		} else {
			lx0 := p1.X + p1.DMX*lw
			ly0 := p1.Y + p1.DMY*lw
			c.emitVert(p1.X+dlx0*lw, p1.Y+dly0*lw, lu, 1.0)
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
			c.emitVert(lx0, ly0, lu, 1.0)
			c.emitVert(lx0, ly0, lu, 1.0)
			c.emitVert(p1.X+dlx1*lw, p1.Y+dly1*lw, lu, 1.0)
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
		}

		c.emitVert(p1.X+dlx1*lw, p1.Y+dly1*lw, lu, 1.0)
		c.emitVert(rx1, ry1, ru, 1.0)
	}
}

func (c *NVGcontext) roundJoin(p0, p1 NVGpoint, lw, rw, lu, ru float32, ncap int) {
	dlx0 := p0.DY
	dly0 := -p0.DX
	dlx1 := p1.DY
	dly1 := -p1.DX

	if (p1.Flags & PtLeft) != 0 {
		lx0, ly0, lx1, ly1 := chooseBevel((p1.Flags&PrInnerBevel) != 0, p0, p1, lw)
		a0 := float32(math.Atan2(float64(-dly0), float64(-dlx0)))
		a1 := float32(math.Atan2(float64(-dly1), float64(-dlx1)))
		if a1 > a0 {
			a1 -= 2.0 * math.Pi
		}

		c.emitVert(lx0, ly0, lu, 1.0)
		c.emitVert(p1.X-dlx0*rw, p1.Y-dly0*rw, ru, 1.0)

		n := int(math.Ceil(float64(a0-a1)/math.Pi*float64(ncap)))
		if n < 2 {
			n = 2
		}
		if n > ncap {
			n = ncap
		}
		for i := 0; i < n; i++ {
			u := float32(i) / float32(n-1)
			a := a0 + u*(a1-a0)
			rx := p1.X + float32(math.Cos(float64(a)))*rw
			ry := p1.Y + float32(math.Sin(float64(a)))*rw
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
			c.emitVert(rx, ry, ru, 1.0)
		}

		c.emitVert(lx1, ly1, lu, 1.0)
		c.emitVert(p1.X-dlx1*rw, p1.Y-dly1*rw, ru, 1.0)
	} else {
		rx0, ry0, rx1, ry1 := chooseBevel((p1.Flags&PrInnerBevel) != 0, p0, p1, -rw)
		a0 := float32(math.Atan2(float64(dly0), float64(dlx0)))
		a1 := float32(math.Atan2(float64(dly1), float64(dlx1)))
		if a1 < a0 {
			a1 += 2.0 * math.Pi
		}

		c.emitVert(p1.X+dlx0*rw, p1.Y+dly0*rw, lu, 1.0)
		c.emitVert(rx0, ry0, ru, 1.0)

		n := int(math.Ceil(float64(a1-a0)/math.Pi*float64(ncap)))
		if n < 2 {
			n = 2
		}
		if n > ncap {
			n = ncap
		}
		for i := 0; i < n; i++ {
			u := float32(i) / float32(n-1)
			a := a0 + u*(a1-a0)
			lx := p1.X + float32(math.Cos(float64(a)))*lw
			ly := p1.Y + float32(math.Sin(float64(a)))*lw
			c.emitVert(lx, ly, lu, 1.0)
			c.emitVert(p1.X, p1.Y, 0.5, 1.0)
		}

		c.emitVert(p1.X+dlx1*rw, p1.Y+dly1*rw, lu, 1.0)
		c.emitVert(rx1, ry1, ru, 1.0)
	}
}

func (c *NVGcontext) buttCapStart(p NVGpoint, dx, dy, w, d, aa, u0, u1 float32) {
	px := p.X - dx*d
	py := p.Y - dy*d
	dlx := dy
	dly := -dx
	c.emitVert(px+dlx*w-dx*aa, py+dly*w-dy*aa, u0, 0.0)
	c.emitVert(px-dlx*w-dx*aa, py-dly*w-dy*aa, u1, 0.0)
	c.emitVert(px+dlx*w, py+dly*w, u0, 1.0)
	c.emitVert(px-dlx*w, py-dly*w, u1, 1.0)
}

func (c *NVGcontext) buttCapEnd(p NVGpoint, dx, dy, w, d, aa, u0, u1 float32) {
	px := p.X + dx*d
	py := p.Y + dy*d
	dlx := dy
	dly := -dx
	c.emitVert(px+dlx*w, py+dly*w, u0, 1.0)
	c.emitVert(px-dlx*w, py-dly*w, u1, 1.0)
	c.emitVert(px+dlx*w+dx*aa, py+dly*w+dy*aa, u0, 0.0)
	c.emitVert(px-dlx*w+dx*aa, py-dly*w+dy*aa, u1, 0.0)
}

func (c *NVGcontext) roundCapStart(p NVGpoint, dx, dy, w float32, ncap int, u0, u1 float32) {
	px := p.X
	py := p.Y
	dlx := dy
	dly := -dx
	for i := 0; i < ncap; i++ {
		a := float32(i) / float32(ncap-1) * math.Pi
		ax := float32(math.Cos(float64(a))) * w
		ay := float32(math.Sin(float64(a))) * w
		c.emitVert(px-dlx*ax-dx*ay, py-dly*ax-dy*ay, u0, 1.0)
		c.emitVert(px, py, 0.5, 1.0)
	}
	c.emitVert(px+dlx*w, py+dly*w, u0, 1.0)
	c.emitVert(px-dlx*w, py-dly*w, u1, 1.0)
}

func (c *NVGcontext) roundCapEnd(p NVGpoint, dx, dy, w float32, ncap int, u0, u1 float32) {
	px := p.X
	py := p.Y
	dlx := dy
	dly := -dx
	c.emitVert(px+dlx*w, py+dly*w, u0, 1.0)
	c.emitVert(px-dlx*w, py-dly*w, u1, 1.0)
	for i := 0; i < ncap; i++ {
		a := float32(i) / float32(ncap-1) * math.Pi
		ax := float32(math.Cos(float64(a))) * w
		ay := float32(math.Sin(float64(a))) * w
		c.emitVert(px, py, 0.5, 1.0)
		c.emitVert(px-dlx*ax+dx*ay, py-dly*ax+dy*ay, u0, 1.0)
	}
}

func (c *NVGcontext) ExpandFill(fringe float32, lineJoin uint8, miterLimit float32) {
	c.flattenPaths()
	aa := fringe
	hasFringe := aa > 0.0
	c.calculateJoins(aa, float32(lineJoin), miterLimit)

	for pi := range c.Paths {
		path := &c.Paths[pi]
		pts := c.Points[path.First : path.First+path.Count]
		n := len(pts)
		if n < 3 {
			continue
		}

		woff := float32(0.5) * aa
		path.FillStart = len(c.Verts)
		if hasFringe {
			for i := 0; i < n; i++ {
				p0 := pts[(i+n-1)%n]
				p1 := pts[i]
				if (p1.Flags & PtBevel) != 0 {
					dlx0 := p0.DY
					dly0 := -p0.DX
					dlx1 := p1.DY
					dly1 := -p1.DX
					if (p1.Flags & PtLeft) != 0 {
						lx := p1.X + p1.DMX*woff
						ly := p1.Y + p1.DMY*woff
						c.emitVert(lx, ly, 0.5, 1.0)
					} else {
						lx0 := p1.X + dlx0*woff
						ly0 := p1.Y + dly0*woff
						lx1 := p1.X + dlx1*woff
						ly1 := p1.Y + dly1*woff
						c.emitVert(lx0, ly0, 0.5, 1.0)
						c.emitVert(lx1, ly1, 0.5, 1.0)
					}
				} else {
					c.emitVert(p1.X+(p1.DMX*woff), p1.Y+(p1.DMY*woff), 0.5, 1.0)
				}
			}
		} else {
			for i := 0; i < n; i++ {
				c.emitVert(pts[i].X, pts[i].Y, 0.5, 1.0)
			}
		}
		path.FillCount = len(c.Verts) - path.FillStart

		// Anti-alias fringe strip
		if hasFringe {
			lw := woff + aa
			rw := woff
			lu := float32(0.0)
			ru := float32(1.0)
			if len(c.Paths) == 1 && path.Convex {
				lw = woff
				lu = 0.5
			}
			path.StrokeStart = len(c.Verts)
			for i := 0; i < n; i++ {
				p0 := pts[(i+n-1)%n]
				p1 := pts[i]
				if (p1.Flags & (PtBevel | PrInnerBevel)) != 0 {
					c.bevelJoin(p0, p1, lw, rw, lu, ru)
				} else {
					c.emitVert(p1.X+(p1.DMX*lw), p1.Y+(p1.DMY*lw), lu, 1.0)
					c.emitVert(p1.X-(p1.DMX*rw), p1.Y-(p1.DMY*rw), ru, 1.0)
				}
			}
			// Loop back to close fringe strip
			v0 := c.Verts[path.StrokeStart]
			v1 := c.Verts[path.StrokeStart+1]
			c.emitVert(v0.X, v0.Y, lu, 1.0)
			c.emitVert(v1.X, v1.Y, ru, 1.0)
			path.StrokeCount = len(c.Verts) - path.StrokeStart
		}
	}

	// Emit stencil-cover bounding quad if multi-path or concave
	if len(c.Paths) > 1 || (len(c.Paths) == 1 && !c.Paths[0].Convex) {
		c.emitVert(c.Bounds[2]+aa, c.Bounds[3]+aa, 0.5, 1.0)
		c.emitVert(c.Bounds[2]+aa, c.Bounds[1]-aa, 0.5, 1.0)
		c.emitVert(c.Bounds[0]-aa, c.Bounds[3]+aa, 0.5, 1.0)
		c.emitVert(c.Bounds[0]-aa, c.Bounds[1]-aa, 0.5, 1.0)
	}
}

func curveDivs(r, arc, tol float32) int {
	da := float32(math.Acos(float64(r / (r + tol)))) * 2.0
	if da < 1e-4 {
		da = 1e-4
	}
	n := int(math.Ceil(float64(arc / da)))
	if n < 2 {
		n = 2
	}
	return n
}

func (c *NVGcontext) ExpandStroke(strokeWidth, fringe float32, lineCap, lineJoin uint8, miterLimit float32) {
	c.flattenPaths()
	aa := fringe
	w := strokeWidth*0.5 + aa*0.5
	ncap := curveDivs(w, math.Pi, c.TessTol)
	if ncap > 16 {
		ncap = 16
	}
	c.calculateJoins(w, float32(lineJoin), miterLimit)

	u0 := float32(0.0)
	u1 := float32(1.0)
	if aa == 0.0 {
		u0 = 0.5
		u1 = 0.5
	}

	for pi := range c.Paths {
		path := &c.Paths[pi]
		pts := c.Points[path.First : path.First+path.Count]
		n := len(pts)
		if n < 2 {
			continue
		}

		path.StrokeStart = len(c.Verts)
		loop := path.Closed

		if !loop {
			p0 := pts[0]
			p1 := pts[1]
			dx := p1.X - p0.X
			dy := p1.Y - p0.Y
			normalizeF32(&dx, &dy)
			switch lineCap {
			case CapButt:
				c.buttCapStart(p0, dx, dy, w, -aa*0.5, aa, u0, u1)
			case CapSquare:
				c.buttCapStart(p0, dx, dy, w, w-aa, aa, u0, u1)
			case CapRound:
				c.roundCapStart(p0, dx, dy, w, ncap, u0, u1)
			}
		}

		s := 1
		e := n - 1
		if loop {
			s = 0
			e = n
		}
		for j := s; j < e; j++ {
			p0 := pts[(j+n-1)%n]
			p1 := pts[j]
			if (p1.Flags & (PtBevel | PrInnerBevel)) != 0 {
				if lineJoin == JoinRound {
					c.roundJoin(p0, p1, w, w, u0, u1, ncap)
				} else {
					c.bevelJoin(p0, p1, w, w, u0, u1)
				}
			} else {
				c.emitVert(p1.X+(p1.DMX*w), p1.Y+(p1.DMY*w), u0, 1.0)
				c.emitVert(p1.X-(p1.DMX*w), p1.Y-(p1.DMY*w), u1, 1.0)
			}
		}

		if loop {
			v0 := c.Verts[path.StrokeStart]
			v1 := c.Verts[path.StrokeStart+1]
			c.emitVert(v0.X, v0.Y, u0, 1.0)
			c.emitVert(v1.X, v1.Y, u1, 1.0)
		} else {
			p0 := pts[n-2]
			p1 := pts[n-1]
			dx := p1.X - p0.X
			dy := p1.Y - p0.Y
			normalizeF32(&dx, &dy)
			switch lineCap {
			case CapButt:
				c.buttCapEnd(p1, dx, dy, w, -aa*0.5, aa, u0, u1)
			case CapSquare:
				c.buttCapEnd(p1, dx, dy, w, w-aa, aa, u0, u1)
			case CapRound:
				c.roundCapEnd(p1, dx, dy, w, ncap, u0, u1)
			}
		}

		path.StrokeCount = len(c.Verts) - path.StrokeStart
	}
}
