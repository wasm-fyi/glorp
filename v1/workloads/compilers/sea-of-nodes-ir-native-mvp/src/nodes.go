package main

type NodeKind uint8

const (
	NDead NodeKind = iota
	NStart
	NRegion
	NLoop
	NIf
	NIfTrue
	NIfFalse
	NReturn
	NDivMod
	NProj
	NConst
	NParam
	NPhi
	NAdd
	NSub
	NMul
	NDiv
	NAnd
	NOr
	NXor
	NShl
	NShr
	NCmpLT
	NCmpEQ
)

const (
	MaxNodes  = 256
	MaxInputs = 8
	MaxUsers  = 32
)

type Node struct {
	ID        int32
	Kind      NodeKind
	ConstVal  int64
	ProjIdx   uint8
	Inputs    [MaxInputs]int32
	NumInputs uint8
	Users     [MaxUsers]int32
	NumUsers  uint8
}

type Graph struct {
	Nodes    [MaxNodes]Node
	NumNodes int32
	StartID  int32
	RetID    int32
}

func (g *Graph) Reset() {
	for i := int32(0); i < MaxNodes; i++ {
		g.Nodes[i].ID = i
		g.Nodes[i].Kind = NDead
		g.Nodes[i].NumInputs = 0
		g.Nodes[i].NumUsers = 0
	}
	g.NumNodes = 0
	g.StartID = -1
	g.RetID = -1
}

func (g *Graph) IsControl(id int32) bool {
	if id < 0 || id >= g.NumNodes {
		return false
	}
	switch g.Nodes[id].Kind {
	case NStart, NRegion, NLoop, NIf, NIfTrue, NIfFalse, NReturn:
		return true
	}
	return false
}

func (g *Graph) IsCFGBlock(id int32) bool {
	if id < 0 || id >= g.NumNodes {
		return false
	}
	switch g.Nodes[id].Kind {
	case NStart, NRegion, NLoop, NIfTrue, NIfFalse:
		return true
	}
	return false
}

func (g *Graph) addUser(target, user int32) {
	if target < 0 {
		return
	}
	n := &g.Nodes[target]
	for i := uint8(0); i < n.NumUsers; i++ {
		if n.Users[i] == user {
			return
		}
	}
	if n.NumUsers < MaxUsers {
		n.Users[n.NumUsers] = user
		n.NumUsers++
	}
}

func (g *Graph) removeUser(target, user int32) {
	if target < 0 {
		return
	}
	n := &g.Nodes[target]
	for i := uint8(0); i < n.NumUsers; i++ {
		if n.Users[i] == user {
			n.Users[i] = n.Users[n.NumUsers-1]
			n.NumUsers--
			return
		}
	}
}

func (g *Graph) allocNode(kind NodeKind, cval int64, proj uint8) int32 {
	if g.NumNodes >= MaxNodes {
		return 0
	}
	id := g.NumNodes
	g.NumNodes++
	n := &g.Nodes[id]
	n.ID = id
	n.Kind = kind
	n.ConstVal = cval
	n.ProjIdx = proj
	n.NumInputs = 0
	n.NumUsers = 0
	return id
}

func (g *Graph) addIn(id, inID int32) {
	n := &g.Nodes[id]
	if n.NumInputs < MaxInputs {
		n.Inputs[n.NumInputs] = inID
		n.NumInputs++
		g.addUser(inID, id)
	}
}

func (g *Graph) New0(kind NodeKind, cval int64, proj uint8) int32 {
	return g.allocNode(kind, cval, proj)
}

func (g *Graph) New1(kind NodeKind, cval int64, proj uint8, a int32) int32 {
	id := g.allocNode(kind, cval, proj)
	g.addIn(id, a)
	return id
}

func (g *Graph) New2(kind NodeKind, cval int64, proj uint8, a, b int32) int32 {
	id := g.allocNode(kind, cval, proj)
	g.addIn(id, a)
	g.addIn(id, b)
	return id
}

func (g *Graph) New3(kind NodeKind, cval int64, proj uint8, a, b, c int32) int32 {
	id := g.allocNode(kind, cval, proj)
	g.addIn(id, a)
	g.addIn(id, b)
	g.addIn(id, c)
	return id
}

func (g *Graph) SetInput(nodeID int32, slot int, newIn int32) {
	n := &g.Nodes[nodeID]
	oldIn := n.Inputs[slot]
	if oldIn == newIn {
		return
	}
	n.Inputs[slot] = newIn
	stillUses := false
	for i := uint8(0); i < n.NumInputs; i++ {
		if n.Inputs[i] == oldIn {
			stillUses = true
			break
		}
	}
	if !stillUses {
		g.removeUser(oldIn, nodeID)
	}
	g.addUser(newIn, nodeID)
}

func (g *Graph) ReplaceAllUses(oldID, newID int32) {
	if oldID == newID || oldID < 0 {
		return
	}
	var users [MaxUsers]int32
	cnt := g.Nodes[oldID].NumUsers
	for i := uint8(0); i < cnt; i++ {
		users[i] = g.Nodes[oldID].Users[i]
	}
	for i := uint8(0); i < cnt; i++ {
		u := users[i]
		if g.Nodes[u].Kind == NDead {
			continue
		}
		nu := &g.Nodes[u]
		for s := uint8(0); s < nu.NumInputs; s++ {
			if nu.Inputs[s] == oldID {
				nu.Inputs[s] = newID
				g.addUser(newID, u)
			}
		}
		g.removeUser(oldID, u)
	}
}

func (g *Graph) KillNode(id int32) {
	if id < 0 || g.Nodes[id].Kind == NDead {
		return
	}
	n := &g.Nodes[id]
	for i := uint8(0); i < n.NumInputs; i++ {
		g.removeUser(n.Inputs[i], id)
	}
	n.NumInputs = 0
	n.NumUsers = 0
	n.Kind = NDead
}

func (g *Graph) LiveCount() int32 {
	var c int32
	for i := int32(0); i < g.NumNodes; i++ {
		if g.Nodes[i].Kind != NDead {
			c++
		}
	}
	return c
}
