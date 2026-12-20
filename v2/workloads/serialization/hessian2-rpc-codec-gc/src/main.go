package main

import "math"

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func fnv1aBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9E3779B97F4A7C15
	z := *state
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	return z ^ (z >> 31)
}

var (
	gEnc      Encoder
	gDec      Decoder
	gNodes    [64]ObjData
	gConfigs  [8]ObjData
	gPeerBufs [64][4]Val
	gTagBufs  [64][3]MapEntry
	gNodeVals [64][6]Val
	gCfgVals  [8][3]Val
)

var (
	nodeFields = []string{"id", "region", "weight", "tags", "config", "peers"}
	cfgFields  = []string{"retries", "timeoutMs", "tls"}
	regions    = []string{"us-east-1", "us-west-2", "eu-west-1", "ap-south-1"}
)

func buildCyclicServiceGraph(seed uint64) Val {
	for c := 0; c < 8; c++ {
		gCfgVals[c][0] = Val{Kind: KindInt32, I32: int32(2 + (c & 3))}
		gCfgVals[c][1] = Val{Kind: KindInt64, I64: int64(250 + c*150)}
		gCfgVals[c][2] = Val{Kind: KindBool, B: (c & 1) == 0}
		gConfigs[c] = ObjData{
			ClassName: "com.acme.rpc.EndpointConfig",
			Fields:    cfgFields,
			Values:    gCfgVals[c][:],
			GraphID:   int32(100 + c),
		}
	}

	rng := seed
	for i := 0; i < 64; i++ {
		r := splitmix64(&rng)
		gTagBufs[i][0] = MapEntry{
			Key: Val{Kind: KindString, Str: "tier"},
			Val: Val{Kind: KindInt32, I32: int32((r & 7) - 2)},
		}
		gTagBufs[i][1] = MapEntry{
			Key: Val{Kind: KindString, Str: "shard"},
			Val: Val{Kind: KindInt64, I64: int64(int32(r>>8) * 1000)},
		}
		gTagBufs[i][2] = MapEntry{
			Key: Val{Kind: KindString, Str: "trace"},
			Val: Val{Kind: KindBytes, Raw: []byte{byte(i), byte(r), byte(r >> 8), byte(r >> 16)}},
		}

		// Cyclic peer links: self-loop + next + 2-hop + reverse ring backreference
		p0 := &gNodes[(i+1)&63]
		p1 := &gNodes[(i+7)&63]
		p2 := &gNodes[(i+63)&63]
		p3 := &gNodes[i] // direct self-cycle
		gPeerBufs[i][0] = Val{Kind: KindObject, Obj: p0}
		gPeerBufs[i][1] = Val{Kind: KindObject, Obj: p1}
		gPeerBufs[i][2] = Val{Kind: KindObject, Obj: p2}
		gPeerBufs[i][3] = Val{Kind: KindObject, Obj: p3}

		w := float64(int32((r&15)-4)) * 0.5
		if (i & 3) == 0 {
			w = float64(int8((r >> 20) & 0x3F))
		}
		gNodeVals[i][0] = Val{Kind: KindInt32, I32: int32(1000 + i)}
		gNodeVals[i][1] = Val{Kind: KindString, Str: regions[i&3]}
		gNodeVals[i][2] = Val{Kind: KindDouble, F64: w}
		gNodeVals[i][3] = Val{Kind: KindMap, Map: gTagBufs[i][:]}
		gNodeVals[i][4] = Val{Kind: KindObject, Obj: &gConfigs[i&7]}
		gNodeVals[i][5] = Val{Kind: KindList, List: gPeerBufs[i][:]}

		gNodes[i] = ObjData{
			ClassName: "com.acme.rpc.ServiceNode",
			Fields:    nodeFields,
			Values:    gNodeVals[i][:],
			GraphID:   int32(i),
		}
	}

	return Val{Kind: KindObject, Obj: &gNodes[0]}
}

func hashDecodedGraph(root *ObjData) (uint64, int) {
	var visited [maxObjRefs]bool
	var queue [maxObjRefs]*ObjData
	head, tail := 0, 0
	queue[tail] = root
	tail++

	h := uint64(14695981039346656037)
	count := 0
	for head < tail {
		cur := queue[head]
		head++
		if cur == nil || cur.GraphID < 0 || int(cur.GraphID) >= maxObjRefs {
			continue
		}
		if visited[cur.GraphID] {
			h = fnv1a64(h, uint64(cur.GraphID)^0xAA55AA55)
			continue
		}
		visited[cur.GraphID] = true
		count++
		h = fnv1aBytes(h, []byte(cur.ClassName))
		for i := 0; i < len(cur.Values); i++ {
			v := cur.Values[i]
			h = fnv1a64(h, uint64(v.Kind))
			switch v.Kind {
			case KindBool:
				if v.B {
					h = fnv1a64(h, 1)
				} else {
					h = fnv1a64(h, 0)
				}
			case KindInt32:
				// Sign-extend int32 to uint64
				h = fnv1a64(h, uint64(int64(v.I32)))
			case KindInt64:
				h = fnv1a64(h, uint64(v.I64))
			case KindDouble:
				h = fnv1a64(h, math.Float64bits(v.F64))
			case KindString:
				h = fnv1aBytes(h, []byte(v.Str))
			case KindBytes:
				h = fnv1aBytes(h, v.Raw)
			case KindMap:
				for j := 0; j < len(v.Map); j++ {
					h = fnv1aBytes(h, []byte(v.Map[j].Key.Str))
					if v.Map[j].Val.Kind == KindInt32 {
						h = fnv1a64(h, uint64(int64(v.Map[j].Val.I32)))
					} else if v.Map[j].Val.Kind == KindInt64 {
						h = fnv1a64(h, uint64(v.Map[j].Val.I64))
					} else if v.Map[j].Val.Kind == KindBytes {
						h = fnv1aBytes(h, v.Map[j].Val.Raw)
					}
				}
			case KindObject:
				if v.Obj != nil && tail < maxObjRefs {
					queue[tail] = v.Obj
					tail++
				}
			case KindList:
				for j := 0; j < len(v.List); j++ {
					if v.List[j].Kind == KindObject && v.List[j].Obj != nil && tail < maxObjRefs {
						queue[tail] = v.List[j].Obj
						tail++
					}
				}
			}
		}
	}
	return h, count
}

func verifyHessianVectors() bool {
	gEnc.Reset()
	gEnc.WriteInt32(-16)
	gEnc.WriteInt32(47)
	gEnc.WriteInt32(2047)
	gEnc.WriteInt32(-262144)
	gEnc.WriteInt32(0x12345678)
	gEnc.WriteString("hessian2-vector")
	wire := gEnc.Bytes()
	// Expected compact encodings: -16 -> 0x80, 47 -> 0xBF, 2047 -> 0xCF 0xFF
	if len(wire) < 10 || wire[0] != 0x80 || wire[1] != 0xBF || wire[2] != 0xCF || wire[3] != 0xFF {
		return false
	}
	gDec.Reset(wire)
	expected := []int32{-16, 47, 2047, -262144, 0x12345678}
	for i := 0; i < len(expected); i++ {
		v, ok := gDec.ReadInt32()
		if !ok || v != expected[i] {
			return false
		}
	}
	s, ok := gDec.ReadString()
	return ok && s == "hessian2-vector"
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyHessianVectors() {
		return 0xDEAD0001
	}

	totalHash := uint64(14695981039346656037)
	for round := 0; round < 6; round++ {
		rootVal := buildCyclicServiceGraph(0x4845535349414E32 ^ uint64(round)*0x9E3779B97F4A7C15)
		gEnc.Reset()
		args := [3]Val{
			rootVal,
			{Kind: KindString, Str: "cluster-prod-eu-central-long-tenant-identifier-000000000001"},
			{Kind: KindInt64, I64: int64(round) * 1000000000000},
		}
		gEnc.WriteRpcCall("syncTopology", args[:])
		wire := gEnc.Bytes()
		totalHash = fnv1aBytes(totalHash, wire)

		gDec.Reset(wire)
		method, decArgs, ok := gDec.ReadRpcCall()
		if !ok || method != "syncTopology" || len(decArgs) != 3 {
			return 0xDEAD0002
		}
		if decArgs[0].Kind != KindObject || decArgs[0].Obj == nil {
			return 0xDEAD0003
		}
		// Verify cyclic self-reference on decoded root node (peers[3] == root)
		peers := decArgs[0].Obj.Values[5]
		if peers.Kind != KindList || len(peers.List) != 4 || peers.List[3].Obj != decArgs[0].Obj {
			return 0xDEAD0004
		}

		gh, cnt := hashDecodedGraph(decArgs[0].Obj)
		if cnt != 72 { // 64 ServiceNodes + 8 EndpointConfigs
			return 0xDEAD0005
		}
		totalHash = fnv1a64(totalHash, gh)
		totalHash = fnv1a64(totalHash, uint64(decArgs[2].I64))
	}

	return totalHash
}

func main() {}
