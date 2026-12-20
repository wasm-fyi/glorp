package main

import "math"

const (
	PtCorner     uint8 = 0x01
	PtLeft       uint8 = 0x02
	PtBevel      uint8 = 0x04
	PrInnerBevel uint8 = 0x08
)

const (
	WindingCCW uint8 = 1
	WindingCW  uint8 = 2
)

const (
	CapButt uint8 = iota
	CapRound
	CapSquare
)

const (
	JoinMiter uint8 = iota
	JoinRound
	JoinBevel
)

const (
	CmdMoveTo uint8 = iota
	CmdLineTo
	CmdBezierTo
	CmdClose
	CmdWinding
)

type NVGpoint struct {
	X, Y     float32
	DX, DY   float32
	Len      float32
	DMX, DMY float32
	Flags    uint8
}

type NVGpath struct {
	First       int
	Count       int
	Closed      bool
	NBevel      int
	FillStart   int
	FillCount   int
	StrokeStart int
	StrokeCount int
	Winding     uint8
	Convex      bool
}

type NVGvertex struct {
	X, Y, U, V float32
}

type NVGcmd struct {
	Op   uint8
	Args [6]float32
}

type NVGcontext struct {
	Cmds    []NVGcmd
	Points  []NVGpoint
	Paths   []NVGpath
	Verts   []NVGvertex
	Bounds  [4]float32
	DistTol float32
	TessTol float32
	FringeW float32
	LastX   float32
	LastY   float32
}

func newNVGcontext() *NVGcontext {
	return &NVGcontext{
		Cmds:    make([]NVGcmd, 0, 512),
		Points:  make([]NVGpoint, 0, 2048),
		Paths:   make([]NVGpath, 0, 64),
		Verts:   make([]NVGvertex, 0, 8192),
		DistTol: 0.01,
		TessTol: 0.25,
		FringeW: 1.0,
	}
}

func (c *NVGcontext) BeginPath() {
	c.Cmds = c.Cmds[:0]
	c.Points = c.Points[:0]
	c.Paths = c.Paths[:0]
	c.Verts = c.Verts[:0]
	c.Bounds = [4]float32{1e6, 1e6, -1e6, -1e6}
}

func (c *NVGcontext) MoveTo(x, y float32) {
	c.Cmds = append(c.Cmds, NVGcmd{Op: CmdMoveTo, Args: [6]float32{x, y}})
	c.LastX = x
	c.LastY = y
}

func (c *NVGcontext) LineTo(x, y float32) {
	c.Cmds = append(c.Cmds, NVGcmd{Op: CmdLineTo, Args: [6]float32{x, y}})
	c.LastX = x
	c.LastY = y
}

func (c *NVGcontext) BezierTo(c1x, c1y, c2x, c2y, x, y float32) {
	c.Cmds = append(c.Cmds, NVGcmd{Op: CmdBezierTo, Args: [6]float32{c1x, c1y, c2x, c2y, x, y}})
	c.LastX = x
	c.LastY = y
}

func (c *NVGcontext) QuadTo(cx, cy, x, y float32) {
	x0, y0 := c.LastX, c.LastY
	c.BezierTo(
		x0+2.0/3.0*(cx-x0), y0+2.0/3.0*(cy-y0),
		x+2.0/3.0*(cx-x), y+2.0/3.0*(cy-y),
		x, y,
	)
}

func (c *NVGcontext) ClosePath() {
	c.Cmds = append(c.Cmds, NVGcmd{Op: CmdClose})
}

func (c *NVGcontext) PathWinding(dir uint8) {
	c.Cmds = append(c.Cmds, NVGcmd{Op: CmdWinding, Args: [6]float32{float32(dir)}})
}

func (c *NVGcontext) RoundedRect(x, y, w, h, r float32) {
	const kappa90 float32 = 0.5522847493
	rx := r
	if rx > w*0.5 {
		rx = w * 0.5
	}
	if rx > h*0.5 {
		rx = h * 0.5
	}
	if rx < 0.1 {
		c.MoveTo(x, y)
		c.LineTo(x+w, y)
		c.LineTo(x+w, y+h)
		c.LineTo(x, y+h)
		c.ClosePath()
		return
	}
	k := rx * (1.0 - kappa90)
	c.MoveTo(x, y+rx)
	c.LineTo(x, y+h-rx)
	c.BezierTo(x, y+h-k, x+k, y+h, x+rx, y+h)
	c.LineTo(x+w-rx, y+h)
	c.BezierTo(x+w-k, y+h, x+w, y+h-k, x+w, y+h-rx)
	c.LineTo(x+w, y+rx)
	c.BezierTo(x+w, y+k, x+w-k, y, x+w-rx, y)
	c.LineTo(x+rx, y)
	c.BezierTo(x+k, y, x, y+k, x, y+rx)
	c.ClosePath()
}

func ptEquals(x1, y1, x2, y2, tol float32) bool {
	dx := x2 - x1
	dy := y2 - y1
	return dx*dx+dy*dy < tol*tol
}

func crossF32(dx1, dy1, dx2, dy2 float32) float32 {
	return dx1*dy2 - dy1*dx2
}

func normalizeF32(x, y *float32) float32 {
	d := float32(math.Sqrt(float64((*x)*(*x) + (*y)*(*y))))
	if d > 1e-6 {
		id := 1.0 / d
		*x *= id
		*y *= id
	}
	return d
}

func (c *NVGcontext) addPath() {
	c.Paths = append(c.Paths, NVGpath{
		First:   len(c.Points),
		Winding: WindingCCW,
	})
}

func (c *NVGcontext) addPoint(x, y float32, flags uint8) {
	if len(c.Paths) == 0 {
		return
	}
	path := &c.Paths[len(c.Paths)-1]
	if path.Count > 0 {
		pt := &c.Points[len(c.Points)-1]
		if ptEquals(pt.X, pt.Y, x, y, c.DistTol) {
			pt.Flags |= flags
			return
		}
	}
	c.Points = append(c.Points, NVGpoint{X: x, Y: y, Flags: flags})
	path.Count++
}

func (c *NVGcontext) tesselateBezier(x1, y1, x2, y2, x3, y3, x4, y4 float32, level int, flags uint8) {
	if level > 10 {
		return
	}
	x12 := (x1 + x2) * 0.5
	y12 := (y1 + y2) * 0.5
	x23 := (x2 + x3) * 0.5
	y23 := (y2 + y3) * 0.5
	x34 := (x3 + x4) * 0.5
	y34 := (y3 + y4) * 0.5
	x123 := (x12 + x23) * 0.5
	y123 := (y12 + y23) * 0.5

	dx := x4 - x1
	dy := y4 - y1
	d2 := float32(math.Abs(float64((x2-x4)*dy - (y2-y4)*dx)))
	d3 := float32(math.Abs(float64((x3-x4)*dy - (y3-y4)*dx)))

	if (d2+d3)*(d2+d3) < c.TessTol*(dx*dx+dy*dy) {
		c.addPoint(x4, y4, flags)
		return
	}

	x234 := (x23 + x34) * 0.5
	y234 := (y23 + y34) * 0.5
	x1234 := (x123 + x234) * 0.5
	y1234 := (y123 + y234) * 0.5

	c.tesselateBezier(x1, y1, x12, y12, x123, y123, x1234, y1234, level+1, 0)
	c.tesselateBezier(x1234, y1234, x234, y234, x34, y34, x4, y4, level+1, flags)
}

func polyArea(pts []NVGpoint) float32 {
	area := float32(0.0)
	for i := 2; i < len(pts); i++ {
		a := pts[0]
		b := pts[i-1]
		c := pts[i]
		area += (b.X-a.X)*(c.Y-a.Y) - (c.X-a.X)*(b.Y-a.Y)
	}
	return area * 0.5
}

func reversePts(pts []NVGpoint) {
	for i, j := 0, len(pts)-1; i < j; i, j = i+1, j-1 {
		pts[i], pts[j] = pts[j], pts[i]
	}
}

func (c *NVGcontext) flattenPaths() {
	if len(c.Paths) > 0 {
		return
	}
	c.Points = c.Points[:0]
	for _, cmd := range c.Cmds {
		switch cmd.Op {
		case CmdMoveTo:
			c.addPath()
			c.addPoint(cmd.Args[0], cmd.Args[1], PtCorner)
		case CmdLineTo:
			c.addPoint(cmd.Args[0], cmd.Args[1], PtCorner)
		case CmdBezierTo:
			if len(c.Points) > 0 {
				last := c.Points[len(c.Points)-1]
				c.tesselateBezier(
					last.X, last.Y,
					cmd.Args[0], cmd.Args[1],
					cmd.Args[2], cmd.Args[3],
					cmd.Args[4], cmd.Args[5],
					0, PtCorner,
				)
			}
		case CmdClose:
			if len(c.Paths) > 0 {
				c.Paths[len(c.Paths)-1].Closed = true
			}
		case CmdWinding:
			if len(c.Paths) > 0 {
				c.Paths[len(c.Paths)-1].Winding = uint8(cmd.Args[0])
			}
		}
	}

	c.Bounds = [4]float32{1e6, 1e6, -1e6, -1e6}
	for pi := range c.Paths {
		path := &c.Paths[pi]
		pts := c.Points[path.First : path.First+path.Count]
		if len(pts) < 2 {
			continue
		}
		if ptEquals(pts[0].X, pts[0].Y, pts[len(pts)-1].X, pts[len(pts)-1].Y, c.DistTol) {
			path.Count--
			pts = c.Points[path.First : path.First+path.Count]
		}
		if len(pts) > 2 {
			area := polyArea(pts)
			if path.Winding == WindingCCW && area < 0.0 {
				reversePts(pts)
			}
			if path.Winding == WindingCW && area > 0.0 {
				reversePts(pts)
			}
		}
		n := len(pts)
		for i := 0; i < n; i++ {
			p0 := &pts[(i+n-1)%n]
			p1 := &pts[i]
			p0.DX = p1.X - p0.X
			p0.DY = p1.Y - p0.Y
			p0.Len = normalizeF32(&p0.DX, &p0.DY)

			if p0.X < c.Bounds[0] {
				c.Bounds[0] = p0.X
			}
			if p0.Y < c.Bounds[1] {
				c.Bounds[1] = p0.Y
			}
			if p0.X > c.Bounds[2] {
				c.Bounds[2] = p0.X
			}
			if p0.Y > c.Bounds[3] {
				c.Bounds[3] = p0.Y
			}
		}
	}
}

func (c *NVGcontext) calculateJoins(w, lineJoin, miterLimit float32) {
	iw := float32(0.0)
	if w > 0.0 {
		iw = 1.0 / w
	}
	for pi := range c.Paths {
		path := &c.Paths[pi]
		pts := c.Points[path.First : path.First+path.Count]
		n := len(pts)
		if n < 2 {
			continue
		}
		nleft := 0
		path.NBevel = 0
		for i := 0; i < n; i++ {
			p0 := &pts[(i+n-1)%n]
			p1 := &pts[i]

			dlx0 := p0.DY
			dly0 := -p0.DX
			dlx1 := p1.DY
			dly1 := -p1.DX

			p1.DMX = (dlx0 + dlx1) * 0.5
			p1.DMY = (dly0 + dly1) * 0.5
			dmr2 := p1.DMX*p1.DMX + p1.DMY*p1.DMY
			if dmr2 > 0.000001 {
				scale := 1.0 / dmr2
				if scale > 600.0 {
					scale = 600.0
				}
				p1.DMX *= scale
				p1.DMY *= scale
			}

			p1.Flags &= PtCorner
			cross := p1.DX*p0.DY - p0.DX*p1.DY
			if cross > 0.0 {
				nleft++
				p1.Flags |= PtLeft
			}

			limit := float32(1.01)
			minL := p0.Len
			if p1.Len < minL {
				minL = p1.Len
			}
			if minL*iw > limit {
				limit = minL * iw
			}
			if dmr2*limit*limit < 1.0 {
				p1.Flags |= PrInnerBevel
			}

			if (p1.Flags & PtCorner) != 0 {
				if (dmr2*miterLimit*miterLimit < 1.0) || uint8(lineJoin) == JoinBevel || uint8(lineJoin) == JoinRound {
					p1.Flags |= PtBevel
				}
			}
			if (p1.Flags & (PtBevel | PrInnerBevel)) != 0 {
				path.NBevel++
			}
		}
		path.Convex = (nleft == n)
	}
}
