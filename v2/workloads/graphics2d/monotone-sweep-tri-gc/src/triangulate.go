package main

// Linear-time O(k) y-monotone polygon stack triangulator (de Berg et al.)
func (ws *MonotoneWorkspace) triangulateMonotoneFace(face []int) {
	k := len(face)
	if k < 3 {
		return
	}
	if k == 3 {
		if orient(ws.Verts[face[0]], ws.Verts[face[1]], ws.Verts[face[2]]) > 0 {
			ws.Tris = append(ws.Tris, Tri{face[0], face[1], face[2]})
		} else {
			ws.Tris = append(ws.Tris, Tri{face[0], face[2], face[1]})
		}
		return
	}

	// Find top (max Y) and bottom (min Y) vertices in the CCW face cycle
	topIdx := 0
	botIdx := 0
	for i := 1; i < k; i++ {
		if ptAbove(ws.Verts[face[i]], ws.Verts[face[topIdx]]) {
			topIdx = i
		}
		if ptAbove(ws.Verts[face[botIdx]], ws.Verts[face[i]]) {
			botIdx = i
		}
	}

	// Merge left chain (top -> ... -> bot going CCW, i.e., +1) and right chain (top -> ... -> bot going CW, i.e., -1)
	ws.MonotoneV = ws.MonotoneV[:0]
	ws.MonotoneC = ws.MonotoneC[:0]

	li := (topIdx + 1) % k
	ri := (topIdx + k - 1) % k
	ws.MonotoneV = append(ws.MonotoneV, face[topIdx])
	ws.MonotoneC = append(ws.MonotoneC, 0)

	for li != botIdx || ri != botIdx {
		if li == botIdx {
			ws.MonotoneV = append(ws.MonotoneV, face[ri])
			ws.MonotoneC = append(ws.MonotoneC, 1) // right chain
			ri = (ri + k - 1) % k
		} else if ri == botIdx {
			ws.MonotoneV = append(ws.MonotoneV, face[li])
			ws.MonotoneC = append(ws.MonotoneC, 0) // left chain
			li = (li + 1) % k
		} else if ptAbove(ws.Verts[face[li]], ws.Verts[face[ri]]) {
			ws.MonotoneV = append(ws.MonotoneV, face[li])
			ws.MonotoneC = append(ws.MonotoneC, 0)
			li = (li + 1) % k
		} else {
			ws.MonotoneV = append(ws.MonotoneV, face[ri])
			ws.MonotoneC = append(ws.MonotoneC, 1)
			ri = (ri + k - 1) % k
		}
	}
	ws.MonotoneV = append(ws.MonotoneV, face[botIdx])
	ws.MonotoneC = append(ws.MonotoneC, 0)

	emitCCW := func(a, b, c int) {
		if orient(ws.Verts[a], ws.Verts[b], ws.Verts[c]) >= 0 {
			ws.Tris = append(ws.Tris, Tri{a, b, c})
		} else {
			ws.Tris = append(ws.Tris, Tri{a, c, b})
		}
	}

	ws.Stack = ws.Stack[:0]
	ws.Stack = append(ws.Stack, 0, 1)

	for j := 2; j < k-1; j++ {
		uj := ws.MonotoneV[j]
		cj := ws.MonotoneC[j]
		top := ws.Stack[len(ws.Stack)-1]

		if cj != ws.MonotoneC[top] {
			// Different chain: pop all and connect to uj
			for len(ws.Stack) > 1 {
				w1 := ws.MonotoneV[ws.Stack[len(ws.Stack)-1]]
				w2 := ws.MonotoneV[ws.Stack[len(ws.Stack)-2]]
				emitCCW(uj, w1, w2)
				ws.Stack = ws.Stack[:len(ws.Stack)-1]
			}
			ws.Stack = ws.Stack[:0]
			ws.Stack = append(ws.Stack, top, j)
		} else {
			// Same chain: pop while diagonal lies strictly inside the polygon
			lastPopped := ws.Stack[len(ws.Stack)-1]
			ws.Stack = ws.Stack[:len(ws.Stack)-1]
			for len(ws.Stack) > 0 {
				wPrev := ws.Stack[len(ws.Stack)-1]
				o := orient(ws.Verts[ws.MonotoneV[wPrev]], ws.Verts[ws.MonotoneV[lastPopped]], ws.Verts[uj])
				// Left chain bends inward when CCW (o > 0); right chain bends inward when CW (o < 0)
				inside := (cj == 0 && o > 1e-9) || (cj == 1 && o < -1e-9)
				if !inside {
					break
				}
				emitCCW(uj, ws.MonotoneV[lastPopped], ws.VertsIdx(ws.MonotoneV[wPrev]))
				lastPopped = wPrev
				ws.Stack = ws.Stack[:len(ws.Stack)-1]
			}
			ws.Stack = append(ws.Stack, lastPopped, j)
		}
	}

	// Connect bottom vertex u_{k-1} to all remaining stack vertices
	uLast := ws.MonotoneV[k-1]
	for len(ws.Stack) > 1 {
		w1 := ws.MonotoneV[ws.Stack[len(ws.Stack)-1]]
		w2 := ws.MonotoneV[ws.Stack[len(ws.Stack)-2]]
		emitCCW(uLast, w1, w2)
		ws.Stack = ws.Stack[:len(ws.Stack)-1]
	}
}

func (ws *MonotoneWorkspace) VertsIdx(v int) int {
	return v
}

func (ws *MonotoneWorkspace) runTriangulation() {
	ws.buildMonotoneFaces()
	for _, f := range ws.Faces {
		ws.triangulateMonotoneFace(f)
	}
}
