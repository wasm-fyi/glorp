package main

func fnv1a64(h uint64, data []byte) uint64 {
	for _, b := range data {
		h ^= uint64(b)
		h *= 0x100000001b3
	}
	return h
}

//go:export benchmark
func benchmark() uint64 {
	if !verifyVectors() {
		return 0xDEAD000400000001
	}

	checksum := uint64(0xcbf29ce484222325)
	var msg [1024]byte
	var key [48]byte
	var leaves [16][64]byte
	var mac [64]byte
	var root [64]byte

	var w Whirlpool
	for round := 0; round < 32; round++ {
		for i := 0; i < 48; i++ {
			key[i] = byte(round*41 + i*19 + 5)
		}

		// Build 16 leaf hashes across varying unaligned message sizes
		for leaf := 0; leaf < 16; leaf++ {
			msgLen := 29 + ((round*37 + leaf*61) % 990)
			for i := 0; i < msgLen; i++ {
				msg[i] = byte((i*73 + round*17 + leaf*11) ^ (i >> 3))
			}

			w.Reset()
			split := msgLen / 3
			w.Write(msg[:split])
			w.Write(msg[split:])
			w.Sum(&leaves[leaf])
		}

		// Binary Merkle reduction (16 -> 8 -> 4 -> 2 -> 1)
		n := 16
		for n > 1 {
			for i := 0; i < n/2; i++ {
				w.Reset()
				w.Write(leaves[2*i][:])
				w.Write(leaves[2*i+1][:])
				w.Sum(&leaves[i])
			}
			n /= 2
		}
		root = leaves[0]

		hmacWhirlpool(key[:], root[:], &mac)
		checksum = fnv1a64(checksum, root[:])
		checksum = fnv1a64(checksum, mac[:])
	}

	return checksum
}
