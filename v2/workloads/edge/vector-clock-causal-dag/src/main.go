package main

import (
	"crypto/sha256"
	"encoding/binary"
)

const (
	numReplicas = 4
	numKeys     = 64
	numActors   = 16
	numEvents   = 960
)

type rng64 uint64

func (r *rng64) next() uint64 {
	*r += 0x9e3779b97f4a7c15
	z := uint64(*r)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func makePayloadHash(key uint32, dot Dot, version int32) [32]byte {
	var msg [20]byte
	binary.LittleEndian.PutUint32(msg[0:4], key)
	binary.LittleEndian.PutUint32(msg[4:8], dot.Actor)
	binary.LittleEndian.PutUint64(msg[8:16], dot.Seq)
	binary.LittleEndian.PutUint32(msg[16:20], uint32(version))
	return sha256.Sum256(msg[:])
}

func verifyKAT() bool {
	// 1. Causal dominance pruning
	var dvv DVVSet
	sib1 := Sibling{Dot: Dot{Actor: 1, Seq: 1}, ValueHash: makePayloadHash(1, Dot{1, 1}, 1), Replica: 0, Version: 1}
	dvv.Sync(sib1, CausalContext{})
	if len(dvv.Siblings) != 1 {
		return false
	}

	ctx1 := dvv.Context.Clone()
	sib2 := Sibling{Dot: Dot{Actor: 2, Seq: 1}, ValueHash: makePayloadHash(1, Dot{2, 1}, 2), Replica: 1, Version: 2}
	pruned := dvv.Sync(sib2, ctx1)
	if pruned != 1 || len(dvv.Siblings) != 1 || dvv.Siblings[0].Dot != (Dot{2, 1}) {
		return false
	}

	// 2. Concurrent diamond writes preserve both siblings
	repA := dvv.Clone()
	repB := dvv.Clone()
	baseCtx := dvv.Context.Clone()

	repA.Sync(Sibling{Dot: Dot{Actor: 1, Seq: 2}, ValueHash: makePayloadHash(1, Dot{1, 2}, 3), Replica: 0, Version: 3}, baseCtx)
	repB.Sync(Sibling{Dot: Dot{Actor: 3, Seq: 1}, ValueHash: makePayloadHash(1, Dot{3, 1}, 4), Replica: 2, Version: 4}, baseCtx)

	ab := repA.Clone()
	ba := repB.Clone()
	ab.Join(&repB)
	ba.Join(&repA)
	if len(ab.Siblings) != 2 || ab.Digest(1) != ba.Digest(1) {
		return false
	}

	// 3. Resolution after observing both siblings' merged context prunes both ancestors
	mergedCtx := ab.Context.Clone()
	pruned = ab.Sync(Sibling{Dot: Dot{Actor: 1, Seq: 3}, ValueHash: makePayloadHash(1, Dot{1, 3}, 5), Replica: 0, Version: 5}, mergedCtx)
	if pruned != 2 || len(ab.Siblings) != 1 {
		return false
	}

	// 4. Out-of-order dot compaction + CompareClocks check
	var cc CausalContext
	cc.AddDot(Dot{Actor: 7, Seq: 1})
	cc.AddDot(Dot{Actor: 7, Seq: 3})
	if len(cc.Dots) != 1 || cc.MaxSeq(7) != 1 {
		return false
	}
	cc.AddDot(Dot{Actor: 7, Seq: 2})
	if len(cc.Dots) != 0 || cc.MaxSeq(7) != 3 {
		return false
	}

	rel := CompareClocks(
		[]ClockEntry{{Actor: 1, Seq: 2}, {Actor: 2, Seq: 1}},
		[]ClockEntry{{Actor: 1, Seq: 1}, {Actor: 2, Seq: 3}},
	)
	if rel != RelConcurrent {
		return false
	}
	rel2 := CompareClocks(
		[]ClockEntry{{Actor: 1, Seq: 1}, {Actor: 2, Seq: 2}},
		[]ClockEntry{{Actor: 1, Seq: 2}, {Actor: 2, Seq: 2}},
	)
	return rel2 == RelBefore
}

var gReplicas [numReplicas][numKeys]DVVSet
var gActorSeq [numKeys][numActors]uint64

//export benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	for r := 0; r < numReplicas; r++ {
		for k := 0; k < numKeys; k++ {
			gReplicas[r][k].Reset()
		}
	}
	for k := 0; k < numKeys; k++ {
		for a := 0; a < numActors; a++ {
			gActorSeq[k][a] = 0
		}
	}

	prng := rng64(0x243F6A8885A308D3)
	var totalPruned uint64
	var totalConflicts uint64
	var clockRelations uint64

	for step := 0; step < numEvents; step++ {
		key := uint32(prng.next() % numKeys)
		rep := int(prng.next() % numReplicas)
		op := prng.next() % 10

		if op < 6 {
			// Client write on replica: either observes current replica context (75%) or stale context (25% -> concurrent!)
			actor := uint32(prng.next() % numActors)
			gActorSeq[key][actor]++
			seq := gActorSeq[key][actor]

			var clientCtx CausalContext
			if prng.next()%4 != 0 {
				clientCtx = gReplicas[rep][key].Context.Clone()
			} else if len(gReplicas[rep][key].Context.Entries) > 1 {
				// Partial stale context simulating partitioned client
				half := len(gReplicas[rep][key].Context.Entries) / 2
				clientCtx.Entries = make([]ClockEntry, half)
				copy(clientCtx.Entries, gReplicas[rep][key].Context.Entries[:half])
			}

			d := Dot{Actor: actor, Seq: seq}
			sib := Sibling{
				Dot:       d,
				ValueHash: makePayloadHash(key, d, int32(step)),
				Replica:   int16(rep),
				Version:   int32(step + 1),
			}
			totalPruned += uint64(gReplicas[rep][key].Sync(sib, clientCtx))
			if len(gReplicas[rep][key].Siblings) > 1 {
				totalConflicts += uint64(len(gReplicas[rep][key].Siblings) - 1)
			}
		} else if op < 9 {
			// Anti-entropy gossip join between two replicas
			peer := (rep + 1 + int(prng.next()%(numReplicas-1))) % numReplicas
			rel := CompareClocks(gReplicas[rep][key].Context.Entries, gReplicas[peer][key].Context.Entries)
			clockRelations = fnv64(clockRelations, uint64(int8(rel)+8))
			totalPruned += uint64(gReplicas[rep][key].Join(&gReplicas[peer][key]))
		} else {
			// Read-repair sibling reconciliation on replica
			if len(gReplicas[rep][key].Siblings) > 1 {
				actor := uint32(rep)
				gActorSeq[key][actor]++
				d := Dot{Actor: actor, Seq: gActorSeq[key][actor]}
				ctx := gReplicas[rep][key].Context.Clone()
				sib := Sibling{
					Dot:       d,
					ValueHash: makePayloadHash(key, d, int32(step+10000)),
					Replica:   int16(rep),
					Version:   int32(step + 10000),
				}
				totalPruned += uint64(gReplicas[rep][key].Sync(sib, ctx))
			}
		}

		// Periodic cluster-wide anti-entropy sweep
		if step%120 == 119 {
			for k := 0; k < numKeys; k++ {
				for r := 1; r < numReplicas; r++ {
					totalPruned += uint64(gReplicas[0][k].Join(&gReplicas[r][k]))
				}
				for r := 1; r < numReplicas; r++ {
					totalPruned += uint64(gReplicas[r][k].Join(&gReplicas[0][k]))
				}
			}
		}
	}

	// Final convergence round across all replicas and keys
	for k := 0; k < numKeys; k++ {
		for r := 1; r < numReplicas; r++ {
			totalPruned += uint64(gReplicas[0][k].Join(&gReplicas[r][k]))
		}
		for r := 1; r < numReplicas; r++ {
			totalPruned += uint64(gReplicas[r][k].Join(&gReplicas[0][k]))
			if gReplicas[r][k].Digest(uint32(k)) != gReplicas[0][k].Digest(uint32(k)) {
				return 0xDEAD0002
			}
		}
	}

	h := uint64(14695981039346656037)
	h = fnv64(h, totalPruned)
	h = fnv64(h, totalConflicts)
	h = fnv64(h, clockRelations)
	for k := 0; k < numKeys; k++ {
		d := gReplicas[0][k].Digest(uint32(k))
		h = fnv64(h, binary.LittleEndian.Uint64(d[0:8]))
		h = fnv64(h, binary.LittleEndian.Uint64(d[8:16]))
		h = fnv64(h, binary.LittleEndian.Uint64(d[16:24]))
		h = fnv64(h, binary.LittleEndian.Uint64(d[24:32]))
	}
	return h
}

func main() {}
