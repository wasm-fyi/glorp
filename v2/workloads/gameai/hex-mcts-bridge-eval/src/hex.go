package main

const (
	HexN       = 11
	HexCells   = HexN * HexN // 121
	VTop       = 121
	VBot       = 122
	VLeft      = 123
	VRight     = 124
	TotalNodes = 125

	CellEmpty uint8 = 0
	PlayerRed uint8 = 1 // Connects Top (r=0) to Bottom (r=10)
	PlayerBlu uint8 = 2 // Connects Left (c=0) to Right (c=10)
)

type BridgeTemplate struct {
	Partner  int8
	Carrier1 int8
	Carrier2 int8
}

type CellBitmask struct {
	Lo uint64 // bits 0..63
	Hi uint64 // bits 64..120
}

var (
	hexNbrs        [HexCells][6]uint8
	hexNbrCount    [HexCells]uint8
	hexNbrMask     [HexCells]CellBitmask
	hexBridges     [HexCells][6]BridgeTemplate
	hexBridgeCount [HexCells]uint8
)

func initHexTopology() {
	dr := [6]int{-1, -1, 0, 0, 1, 1}
	dc := [6]int{0, 1, -1, 1, -1, 0}

	// 6 virtual-connection bridge offsets and their 2 shared carrier offsets.
	bOffsets := [6][6]int{
		{-2, 1, -1, 0, -1, 1},
		{-1, 2, -1, 1, 0, 1},
		{1, 1, 0, 1, 1, 0},
		{2, -1, 1, 0, 1, -1},
		{1, -2, 1, -1, 0, -1},
		{-1, -1, 0, -1, -1, 0},
	}

	for r := 0; r < HexN; r++ {
		for c := 0; c < HexN; c++ {
			sq := r*HexN + c
			var cnt uint8
			var mLo, mHi uint64
			for k := 0; k < 6; k++ {
				nr := r + dr[k]
				nc := c + dc[k]
				if nr >= 0 && nr < HexN && nc >= 0 && nc < HexN {
					nsq := nr*HexN + nc
					hexNbrs[sq][cnt] = uint8(nsq)
					cnt++
					if nsq < 64 {
						mLo |= uint64(1) << uint(nsq)
					} else {
						mHi |= uint64(1) << uint(nsq-64)
					}
				}
			}
			hexNbrCount[sq] = cnt
			hexNbrMask[sq] = CellBitmask{Lo: mLo, Hi: mHi}

			var bCnt uint8
			for k := 0; k < 6; k++ {
				pr := r + bOffsets[k][0]
				pc := c + bOffsets[k][1]
				c1r := r + bOffsets[k][2]
				c1c := c + bOffsets[k][3]
				c2r := r + bOffsets[k][4]
				c2c := c + bOffsets[k][5]
				if pr >= 0 && pr < HexN && pc >= 0 && pc < HexN &&
					c1r >= 0 && c1r < HexN && c1c >= 0 && c1c < HexN &&
					c2r >= 0 && c2r < HexN && c2c >= 0 && c2c < HexN {
					hexBridges[sq][bCnt] = BridgeTemplate{
						Partner:  int8(pr*HexN + pc),
						Carrier1: int8(c1r*HexN + c1c),
						Carrier2: int8(c2r*HexN + c2c),
					}
					bCnt++
				}
			}
			hexBridgeCount[sq] = bCnt
		}
	}
}

type HexBoard struct {
	Cells  [HexCells]uint8
	Parent [TotalNodes]uint8
	Rank   [TotalNodes]uint8
}

func (b *HexBoard) Reset() {
	for i := 0; i < HexCells; i++ {
		b.Cells[i] = CellEmpty
	}
	for i := 0; i < TotalNodes; i++ {
		b.Parent[i] = uint8(i)
		b.Rank[i] = 0
	}
}

func (b *HexBoard) CopyFrom(src *HexBoard) {
	b.Cells = src.Cells
	b.Parent = src.Parent
	b.Rank = src.Rank
}

func (b *HexBoard) Find(x int) int {
	for int(b.Parent[x]) != x {
		p := int(b.Parent[x])
		b.Parent[x] = b.Parent[p]
		x = p
	}
	return x
}

func (b *HexBoard) Union(a, c int) {
	ra := b.Find(a)
	rb := b.Find(c)
	if ra == rb {
		return
	}
	if b.Rank[ra] < b.Rank[rb] {
		ra, rb = rb, ra
	}
	b.Parent[rb] = uint8(ra)
	if b.Rank[ra] == b.Rank[rb] {
		b.Rank[ra]++
	}
}

func (b *HexBoard) Play(sq int, player uint8) {
	b.Cells[sq] = player
	r := sq / HexN
	c := sq % HexN
	if player == PlayerRed {
		if r == 0 {
			b.Union(sq, VTop)
		}
		if r == HexN-1 {
			b.Union(sq, VBot)
		}
	} else {
		if c == 0 {
			b.Union(sq, VLeft)
		}
		if c == HexN-1 {
			b.Union(sq, VRight)
		}
	}

	cnt := int(hexNbrCount[sq])
	for i := 0; i < cnt; i++ {
		nb := int(hexNbrs[sq][i])
		if b.Cells[nb] == player {
			b.Union(sq, nb)
		}
	}
}

func (b *HexBoard) Winner() uint8 {
	if b.Find(VTop) == b.Find(VBot) {
		return PlayerRed
	}
	if b.Find(VLeft) == b.Find(VRight) {
		return PlayerBlu
	}
	return CellEmpty
}

// findBridgeSave checks if opponent's move at `oppMove` intruded into a carrier of
// any friendly virtual-connection bridge (or edge-bridge), returning the saving carrier cell or -1.
func (b *HexBoard) findBridgeSave(oppMove int, friendly uint8) int {
	// 1. Interior stone-to-stone bridges touching `oppMove` as a carrier.
	// Since `oppMove` is a carrier of bridge (a, b), both `a` and `b` are 6-neighbors of `oppMove`!
	cnt := int(hexNbrCount[oppMove])
	for i := 0; i < cnt; i++ {
		a := int(hexNbrs[oppMove][i])
		if b.Cells[a] != friendly {
			continue
		}
		bc := int(hexBridgeCount[a])
		for k := 0; k < bc; k++ {
			bt := hexBridges[a][k]
			p := int(bt.Partner)
			if b.Cells[p] != friendly {
				continue
			}
			if int(bt.Carrier1) == oppMove && b.Cells[int(bt.Carrier2)] == CellEmpty {
				return int(bt.Carrier2)
			}
			if int(bt.Carrier2) == oppMove && b.Cells[int(bt.Carrier1)] == CellEmpty {
				return int(bt.Carrier1)
			}
		}
	}

	// 2. Border edge-bridges (row 1 to Top, row N-2 to Bot for Red; col 1 to Left, col N-2 to Right for Blue).
	r := oppMove / HexN
	c := oppMove % HexN
	if friendly == PlayerRed {
		if r == 0 {
			if c > 0 && b.Cells[HexN+c-1] == PlayerRed && b.Cells[c-1] == CellEmpty {
				return c - 1
			}
			if b.Cells[HexN+c] == PlayerRed && c+1 < HexN && b.Cells[c+1] == CellEmpty {
				return c + 1
			}
		} else if r == HexN-1 {
			base := (HexN - 1) * HexN
			up := (HexN - 2) * HexN
			if b.Cells[up+c] == PlayerRed && c > 0 && b.Cells[base+c-1] == CellEmpty {
				return base + c - 1
			}
			if c+1 < HexN && b.Cells[up+c+1] == PlayerRed && b.Cells[base+c+1] == CellEmpty {
				return base + c + 1
			}
		}
	} else {
		if c == 0 {
			if r > 0 && b.Cells[(r-1)*HexN+1] == PlayerBlu && b.Cells[(r-1)*HexN] == CellEmpty {
				return (r - 1) * HexN
			}
			if b.Cells[r*HexN+1] == PlayerBlu && r+1 < HexN && b.Cells[(r+1)*HexN] == CellEmpty {
				return (r + 1) * HexN
			}
		} else if c == HexN-1 {
			if b.Cells[r*HexN+HexN-2] == PlayerBlu && r > 0 && b.Cells[(r-1)*HexN+HexN-1] == CellEmpty {
				return (r - 1)*HexN + HexN - 1
			}
			if r+1 < HexN && b.Cells[(r+1)*HexN+HexN-2] == PlayerBlu && b.Cells[(r+1)*HexN+HexN-1] == CellEmpty {
				return (r + 1)*HexN + HexN - 1
			}
		}
	}
	return -1
}

// evalShortestBridgeDist computes 0-1 BFS distance across the board for `player`
// (own stones = cost 0, empty = cost 1, opponent = impassable).
func (b *HexBoard) evalShortestBridgeDist(player uint8) int {
	var dist [HexCells]int
	var deque [HexCells * 2]int
	for i := 0; i < HexCells; i++ {
		dist[i] = 999
	}
	head := HexCells
	tail := HexCells
	opp := PlayerBlu
	if player == PlayerBlu {
		opp = PlayerRed
	}

	if player == PlayerRed {
		for c := 0; c < HexN; c++ {
			if b.Cells[c] == opp {
				continue
			}
			w := 1
			if b.Cells[c] == player {
				w = 0
			}
			dist[c] = w
			if w == 0 {
				head--
				deque[head] = c
			} else {
				deque[tail] = c
				tail++
			}
		}
	} else {
		for r := 0; r < HexN; r++ {
			sq := r * HexN
			if b.Cells[sq] == opp {
				continue
			}
			w := 1
			if b.Cells[sq] == player {
				w = 0
			}
			dist[sq] = w
			if w == 0 {
				head--
				deque[head] = sq
			} else {
				deque[tail] = sq
				tail++
			}
		}
	}

	for head < tail {
		u := deque[head]
		head++
		du := dist[u]
		cnt := int(hexNbrCount[u])
		for i := 0; i < cnt; i++ {
			v := int(hexNbrs[u][i])
			if b.Cells[v] == opp {
				continue
			}
			w := 1
			if b.Cells[v] == player {
				w = 0
			}
			nd := du + w
			if nd < dist[v] {
				dist[v] = nd
				if w == 0 {
					head--
					deque[head] = v
				} else {
					deque[tail] = v
					tail++
				}
			}
		}
	}

	best := 999
	if player == PlayerRed {
		base := (HexN - 1) * HexN
		for c := 0; c < HexN; c++ {
			if dist[base+c] < best {
				best = dist[base+c]
			}
		}
	} else {
		for r := 0; r < HexN; r++ {
			if dist[r*HexN+HexN-1] < best {
				best = dist[r*HexN+HexN-1]
			}
		}
	}
	return best
}
