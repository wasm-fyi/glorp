package main

import (
	"encoding/binary"
	"math/bits"
)

var (
	gGrammar LL1Grammar
	gTokens  TokenStream
	gDriver  PredictiveDriver
	gSrcBuf  [4096]byte
)

const katProgram = `
fn fib(n, acc) {
  if (n < 2) {
    return acc + n;
  } else {
    return fib(n - 1, acc + n);
  }
}
let res = fib(10, 0) * 2 + -3;
let flag = !(res == 42) + (1 < 2);
`

const katBroken = `
let a = 10 + * 5;
let b = (a + 3) * 4;
if (b < 100) {
  let c = b - 1;
}
`

func splitmix64(s *uint64) uint64 {
	*s += 0x9e3779b97f4a7c15
	z := *s
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func appendStr(buf []byte, pos int, s string) int {
	for i := 0; i < len(s) && pos < len(buf); i++ {
		buf[pos] = s[i]
		pos++
	}
	return pos
}

func appendInt(buf []byte, pos int, v int) int {
	if v == 0 {
		if pos < len(buf) {
			buf[pos] = '0'
			pos++
		}
		return pos
	}
	var tmp [12]byte
	t := 0
	for v > 0 {
		tmp[t] = byte('0' + (v % 10))
		v /= 10
		t++
	}
	for t > 0 && pos < len(buf) {
		t--
		buf[pos] = tmp[t]
		pos++
	}
	return pos
}

func generateCorpus(seed uint64, injectErr bool) []byte {
	rng := seed
	pos := 0
	pos = appendStr(gSrcBuf[:], pos, "fn step(x, y) {\n  if (x < y) { return x * 2 + 1; } else { return y - 1; }\n}\n")
	pos = appendStr(gSrcBuf[:], pos, "let total = 1;\n")
	for i := 0; i < 16; i++ {
		if injectErr && i == 6 {
			pos = appendStr(gSrcBuf[:], pos, "let bad = (1 + * 3;\n")
			continue
		}
		k := splitmix64(&rng) % 4
		switch k {
		case 0:
			pos = appendStr(gSrcBuf[:], pos, "let v")
			pos = appendInt(gSrcBuf[:], pos, i)
			pos = appendStr(gSrcBuf[:], pos, " = step(total, ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%50)+2)
			pos = appendStr(gSrcBuf[:], pos, ") + ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%17)+1)
			pos = appendStr(gSrcBuf[:], pos, ";\n")
		case 1:
			pos = appendStr(gSrcBuf[:], pos, "total = (total + ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%25)+1)
			pos = appendStr(gSrcBuf[:], pos, ") * ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%7)+2)
			pos = appendStr(gSrcBuf[:], pos, " / 3;\n")
		case 2:
			pos = appendStr(gSrcBuf[:], pos, "if (total < ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%80)+20)
			pos = appendStr(gSrcBuf[:], pos, ") { total = total + 5; } else { total = total - 2; }\n")
		default:
			pos = appendStr(gSrcBuf[:], pos, "let cmp")
			pos = appendInt(gSrcBuf[:], pos, i)
			pos = appendStr(gSrcBuf[:], pos, " = !(total == ")
			pos = appendInt(gSrcBuf[:], pos, int(splitmix64(&rng)%30))
			pos = appendStr(gSrcBuf[:], pos, ");\n")
		}
	}
	return gSrcBuf[:pos]
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !gGrammar.InitAndSolve() {
		return 0xDEAD0001
	}

	// Verify KAT FIRST/FOLLOW properties
	if !gGrammar.Nullable[NT_STMTLIST] || !gGrammar.Nullable[NT_ADDPRIME] || gGrammar.Nullable[NT_EXPR] {
		return 0xDEAD0002
	}
	if (gGrammar.Follow[NT_EXPR] & (uint64(1) << T_RPAREN)) == 0 {
		return 0xDEAD0003
	}

	digest := uint64(0xcbf29ce484222325)
	var tmp [8]byte
	for nt := 0; nt < int(NumNonTerms); nt++ {
		binary.LittleEndian.PutUint64(tmp[:], gGrammar.First[nt]^bits.RotateLeft64(gGrammar.Follow[nt], 17))
		digest = mix64(digest, binary.LittleEndian.Uint64(tmp[:]))
	}

	// KAT 1: valid program
	gTokens.Lex([]byte(katProgram))
	s1 := gDriver.Parse(&gGrammar, &gTokens)
	if !s1.Accepted || s1.SyntaxErrs != 0 {
		return 0xDEAD0004
	}
	digest = mix64(digest, s1.DerivDigest)

	// KAT 2: broken program recovers via FOLLOW-set synchronization
	gTokens.Lex([]byte(katBroken))
	s2 := gDriver.Parse(&gGrammar, &gTokens)
	if s2.SyntaxErrs == 0 || s2.Matches < 12 {
		return 0xDEAD0005
	}
	digest = mix64(digest, s2.DerivDigest)

	for trial := 0; trial < 20; trial++ {
		injectErr := (trial % 4) == 3
		src := generateCorpus(0x20261201+uint64(trial)*733, injectErr)
		gTokens.Lex(src)
		st := gDriver.Parse(&gGrammar, &gTokens)
		if !injectErr && !st.Accepted {
			return 0xDEAD0100 + uint64(trial)
		}
		if injectErr && st.SyntaxErrs == 0 {
			return 0xDEAD0200 + uint64(trial)
		}
		digest = mix64(digest, st.DerivDigest)
		digest = mix64(digest, (uint64(st.Expansions)<<32)|uint64(st.Matches)^uint64(st.MaxDepth))
	}

	return digest
}

func main() {}
