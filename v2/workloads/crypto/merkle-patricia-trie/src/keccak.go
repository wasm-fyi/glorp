package main

import "encoding/binary"

var keccakRC = [24]uint64{
	0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
	0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
	0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
	0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
	0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
	0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
}

var keccakRho = [24]uint{
	1, 3, 6, 10, 15, 21, 28, 36,
	45, 55, 2, 14, 27, 41, 56, 8,
	25, 43, 62, 18, 39, 61, 20, 44,
}

var keccakPi = [24]int{
	10, 7, 11, 17, 18, 3, 5, 16,
	8, 21, 24, 4, 15, 23, 19, 13,
	12, 2, 20, 14, 22, 9, 6, 1,
}

func rol64(x uint64, n uint) uint64 {
	return (x << n) | (x >> (64 - n))
}

func keccakF1600(st *[25]uint64) {
	var bc [5]uint64
	for r := 0; r < 24; r++ {
		for x := 0; x < 5; x++ {
			bc[x] = st[x] ^ st[x+5] ^ st[x+10] ^ st[x+15] ^ st[x+20]
		}
		for x := 0; x < 5; x++ {
			t := bc[(x+4)%5] ^ rol64(bc[(x+1)%5], 1)
			for y := 0; y < 25; y += 5 {
				st[y+x] ^= t
			}
		}
		t := st[1]
		for i := 0; i < 24; i++ {
			j := keccakPi[i]
			bc[0] = st[j]
			st[j] = rol64(t, keccakRho[i])
			t = bc[0]
		}
		for y := 0; y < 25; y += 5 {
			for x := 0; x < 5; x++ {
				bc[x] = st[y+x]
			}
			for x := 0; x < 5; x++ {
				st[y+x] ^= (^bc[(x+1)%5]) & bc[(x+2)%5]
			}
		}
		st[0] ^= keccakRC[r]
	}
}

func keccak256(data []byte) [32]byte {
	const rate = 136
	var st [25]uint64
	var blk [rate]byte

	off := 0
	for off+rate <= len(data) {
		for i := 0; i < 17; i++ {
			st[i] ^= binary.LittleEndian.Uint64(data[off+i*8:])
		}
		keccakF1600(&st)
		off += rate
	}

	rem := len(data) - off
	for i := 0; i < rate; i++ {
		blk[i] = 0
	}
	copy(blk[:], data[off:])
	blk[rem] = 0x01
	blk[rate-1] |= 0x80
	for i := 0; i < 17; i++ {
		st[i] ^= binary.LittleEndian.Uint64(blk[i*8:])
	}
	keccakF1600(&st)

	var out [32]byte
	for i := 0; i < 4; i++ {
		binary.LittleEndian.PutUint64(out[i*8:], st[i])
	}
	return out
}
