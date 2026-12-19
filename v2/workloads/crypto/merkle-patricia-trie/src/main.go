package main

import (
	"bytes"
	"encoding/binary"
)

var (
	gTrie    mptTrie
	gProof   [maxProofSize]proofNode
	gSeed    [8]byte
	gOrder   [256]int
	gKatKeys = [4][8]byte{
		{'d', 'o'},
		{'d', 'o', 'g'},
		{'d', 'o', 'g', 'e'},
		{'h', 'o', 'r', 's', 'e'},
	}
	gKatKlens = [4]int{2, 3, 4, 5}
	gKatVals  = [4][8]byte{
		{'v', 'e', 'r', 'b'},
		{'p', 'u', 'p', 'p', 'y'},
		{'c', 'o', 'i', 'n'},
		{'s', 't', 'a', 'l', 'l', 'i', 'o', 'n'},
	}
	gKatVlens = [4]int{4, 5, 4, 8}
	gAbsKeys  = [3][4]byte{
		{'c', 'a', 't'},
		{'d', 'o', 'g', 's'},
		{'d'},
	}
	gAbsLens = [3]int{3, 4, 1}
)

func fnv1aU64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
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

func verifyKAT() uint32 {
	// 1. Empty trie root == Keccak256([0x80]) = 56e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421
	gTrie.reset()
	emptyRoot := gTrie.rootHash()
	exactEmpty := [32]byte{
		0x56, 0xe8, 0x1f, 0x17, 0x1b, 0xcc, 0x55, 0xa6,
		0xff, 0x83, 0x45, 0xe6, 0x92, 0xc0, 0xf8, 0x6e,
		0x5b, 0x48, 0xe0, 0x1b, 0x99, 0x6c, 0xad, 0xc0,
		0x01, 0x62, 0x2f, 0xb5, 0xe3, 0x63, 0xb4, 0x21,
	}
	if emptyRoot != exactEmpty {
		return 0xDEAD0001
	}

	// 2. Classic Ethereum MPT vector: do/dog/doge/horse
	// Expected root: 5991bb8c6514148a29db676a14ac506cd2cd5775ace63c30a4fe457715e9ac84
	for i := 0; i < 4; i++ {
		gTrie.insert(gKatKeys[i][:gKatKlens[i]], gKatVals[i][:gKatVlens[i]])
	}
	root := gTrie.rootHash()
	exactPuppy := [32]byte{
		0x59, 0x91, 0xbb, 0x8c, 0x65, 0x14, 0x14, 0x8a,
		0x29, 0xdb, 0x67, 0x6a, 0x14, 0xac, 0x50, 0x6c,
		0xd2, 0xcd, 0x57, 0x75, 0xac, 0xe6, 0x3c, 0x30,
		0xa4, 0xfe, 0x45, 0x77, 0x15, 0xe9, 0xac, 0x84,
	}
	if root != exactPuppy {
		return 0xDEAD0002
	}

	// Insertion-order independence check (reverse order must yield identical root)
	gTrie.reset()
	for i := 3; i >= 0; i-- {
		gTrie.insert(gKatKeys[i][:gKatKlens[i]], gKatVals[i][:gKatVlens[i]])
	}
	if gTrie.rootHash() != exactPuppy {
		return 0xDEAD0003
	}

	// Inclusion proofs for all 4 keys
	for i := 0; i < 4; i++ {
		plen := gTrie.prove(gKatKeys[i][:gKatKlens[i]], &gProof)
		val, found, valid := verifyMPTProof(root, gKatKeys[i][:gKatKlens[i]], gProof[:plen])
		if !valid || !found || !bytes.Equal(val, gKatVals[i][:gKatVlens[i]]) {
			return 0xDEAD0004
		}
	}

	// Exclusion proofs for absent keys
	for i := 0; i < 3; i++ {
		plen := gTrie.prove(gAbsKeys[i][:gAbsLens[i]], &gProof)
		_, found, valid := verifyMPTProof(root, gAbsKeys[i][:gAbsLens[i]], gProof[:plen])
		if !valid || found {
			return 0xDEAD0005
		}
	}

	// Tampered proof rejection
	plen := gTrie.prove(gKatKeys[3][:gKatKlens[3]], &gProof)
	gProof[0].rlp[0] ^= 0xff
	_, _, valid := verifyMPTProof(root, gKatKeys[3][:gKatKlens[3]], gProof[:plen])
	if valid {
		return 0xDEAD0006
	}

	return 0
}

type kvEntry struct {
	key [32]byte
	val [48]byte
}

var gEntries [256]kvEntry

func sortOrder(order []int) {
	// Insertion/shell sort with zero heap allocations
	n := len(order)
	for gap := n / 2; gap > 0; gap /= 2 {
		for i := gap; i < n; i++ {
			tmp := order[i]
			j := i
			for j >= gap && bytes.Compare(gEntries[order[j-gap]].key[:], gEntries[tmp].key[:]) > 0 {
				order[j] = order[j-gap]
				j -= gap
			}
			order[j] = tmp
		}
	}
}

//go:export benchmark
func benchmark() uint64 {
	if err := verifyKAT(); err != 0 {
		return uint64(err)
	}

	acc := uint64(14695981039346656037)

	// Synthesize 256 deterministic Keccak-256 account keys + RLP-like state values
	for i := 0; i < 256; i++ {
		binary.LittleEndian.PutUint64(gSeed[:], uint64(i+1)*0x9e3779b97f4a7c15)
		gEntries[i].key = keccak256(gSeed[:])
		h1 := keccak256(gEntries[i].key[:])
		copy(gEntries[i].val[:32], h1[:])
		binary.LittleEndian.PutUint64(gEntries[i].val[32:40], uint64(i*17+3))
		binary.LittleEndian.PutUint64(gEntries[i].val[40:48], uint64(i*i+11))
	}

	for i := range gOrder {
		gOrder[i] = i
	}
	sortOrder(gOrder[:])

	// Insert all 256 keys into MPT
	gTrie.reset()
	for i := 0; i < 256; i++ {
		idx := gOrder[i]
		gTrie.insert(gEntries[idx].key[:], gEntries[idx].val[:])
	}
	root1 := gTrie.rootHash()
	acc = fnv1aBytes(acc, root1[:])

	// Update 64 keys and delete 32 keys
	for i := 0; i < 64; i++ {
		gEntries[i].val[0] ^= 0x5a
		gTrie.insert(gEntries[i].key[:], gEntries[i].val[:])
	}
	for i := 192; i < 224; i++ {
		gTrie.delete(gEntries[i].key[:])
	}
	root2 := gTrie.rootHash()
	acc = fnv1aBytes(acc, root2[:])

	// Verify 64 inclusion proofs and 32 exclusion proofs on updated trie
	for i := 0; i < 64; i++ {
		plen := gTrie.prove(gEntries[i].key[:], &gProof)
		val, found, valid := verifyMPTProof(root2, gEntries[i].key[:], gProof[:plen])
		if !valid || !found || !bytes.Equal(val, gEntries[i].val[:]) {
			return 0xDEAD0007
		}
		acc = fnv1aU64(acc, uint64(plen))
		acc = fnv1aBytes(acc, val)
	}
	for i := 192; i < 224; i++ {
		plen := gTrie.prove(gEntries[i].key[:], &gProof)
		_, found, valid := verifyMPTProof(root2, gEntries[i].key[:], gProof[:plen])
		if !valid || found {
			return 0xDEAD0008
		}
		acc = fnv1aU64(acc, uint64(plen))
	}

	return acc
}

func main() {}
