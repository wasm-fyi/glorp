package main

type MolPair struct {
	G1 MolGraph
	G2 MolGraph
}

type rng64 uint64

func (r *rng64) next() uint64 {
	*r += 0x9e3779b97f4a7c15
	z := uint64(*r)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func buildScaffoldMolecule(g *MolGraph, n int, ringSize int, seed uint64) {
	g.Reset(n)
	r := rng64(seed)
	atoms := [7]AtomKind{AtomC, AtomN, AtomO, AtomS, AtomF, AtomCl, AtomP}

	for i := 0; i < n; i++ {
		if i < ringSize {
			if (r.next() % 5) == 0 {
				g.Atoms[i] = atoms[1+(r.next()%2)]
			} else {
				g.Atoms[i] = AtomC
			}
		} else {
			g.Atoms[i] = atoms[r.next()%6]
		}
	}

	// Core aromatic/aliphatic ring
	for i := 0; i < ringSize; i++ {
		nxt := (i + 1) % ringSize
		order := uint8(1)
		if ringSize == 6 {
			order = 4 // aromatic
		} else if (i & 1) == 0 {
			order = 2
		}
		g.AddBond(i, nxt, order)
	}

	// Substituent branches / fused link
	for i := ringSize; i < n; i++ {
		parent := int(r.next() % uint64(i))
		order := uint8(1)
		if (r.next() % 4) == 0 && g.Atoms[i] == AtomO {
			order = 2
		}
		g.AddBond(parent, i, order)
		if i+1 < n && (r.next()%5) == 0 {
			other := int(r.next() % uint64(ringSize))
			if other != parent {
				g.AddBond(i, other, 1)
			}
		}
	}
}

func mutateMolecule(src, dst *MolGraph, seed uint64) {
	r := rng64(seed)
	// Choose a permutation of vertices + 1-2 atom substitutions + optional add/del atom + bond edits
	n2 := src.N
	delta := int(r.next()%3) - 1 // -1, 0, or +1
	if n2+delta >= 5 && n2+delta <= 9 {
		n2 += delta
	}
	dst.Reset(n2)

	common := src.N
	if n2 < common {
		common = n2
	}

	var perm [maxAtoms]int
	for i := 0; i < n2; i++ {
		perm[i] = i
	}
	for i := n2 - 1; i > 0; i-- {
		j := int(r.next() % uint64(i+1))
		perm[i], perm[j] = perm[j], perm[i]
	}

	atoms := [6]AtomKind{AtomC, AtomN, AtomO, AtomS, AtomF, AtomCl}
	for i := 0; i < common; i++ {
		p := perm[i]
		dst.Atoms[p] = src.Atoms[i]
		if (r.next() % 4) == 0 {
			dst.Atoms[p] = atoms[r.next()%6]
		}
	}
	for i := common; i < n2; i++ {
		p := perm[i]
		dst.Atoms[p] = atoms[r.next()%5]
	}

	for i := 0; i < common; i++ {
		for j := i + 1; j < common; j++ {
			b := src.Bonds[i][j]
			if b != 0 {
				if (r.next() % 7) == 0 {
					continue // bond deletion
				}
				nb := b
				if (r.next() % 6) == 0 {
					nb = 1 + uint8(r.next()%3)
				}
				dst.AddBond(perm[i], perm[j], nb)
			}
		}
	}
	// Attach extra atoms or cross-ring bond
	for i := common; i < n2; i++ {
		parent := int(r.next() % uint64(common))
		dst.AddBond(perm[parent], perm[i], 1)
	}
	if n2 >= 4 && (r.next()%2) == 0 {
		u := int(r.next() % uint64(n2))
		v := int(r.next() % uint64(n2))
		if u != v && dst.Bonds[u][v] == 0 {
			dst.AddBond(u, v, 1)
		}
	}
}
