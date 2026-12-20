package main

import (
	"encoding/binary"
	"math"
)

type Fnv64a struct {
	state uint64
	buf8  [8]byte
}

func newFnv64a() Fnv64a {
	return Fnv64a{state: 14695981039346656037}
}

func (f *Fnv64a) WriteU32(v uint32) {
	binary.LittleEndian.PutUint32(f.buf8[:4], v)
	h := f.state
	for i := 0; i < 4; i++ {
		h ^= uint64(f.buf8[i])
		h *= 1099511628211
	}
	f.state = h
}

func (f *Fnv64a) WriteU64(v uint64) {
	binary.LittleEndian.PutUint64(f.buf8[:8], v)
	h := f.state
	for i := 0; i < 8; i++ {
		h ^= uint64(f.buf8[i])
		h *= 1099511628211
	}
	f.state = h
}

func (f *Fnv64a) Sum64() uint64 {
	return f.state
}

// Static byte copy buffer so we never allocate []byte(str) on the heap during benchmark()
var gSrcBuf [16384]byte

func copyStringToSrcBuf(s string) []byte {
	n := len(s)
	if n > len(gSrcBuf) {
		n = len(gSrcBuf)
	}
	for i := 0; i < n; i++ {
		gSrcBuf[i] = s[i]
	}
	return gSrcBuf[:n]
}

// runWGSLKAT validates critical WGSL spec behaviors:
// 1. Perfect hash table zero-collision guarantee.
// 2. Template disambiguation: nested `array<vec4<f32>>` splits `>>` into two TemplateEnd tokens,
//    while `a < b && c > d` and `x >> 2u` stay relational/shift operators.
// 3. Nested block comments `/* outer /* inner */ outer */`.
// 4. WGSL std140/storage struct alignment (`vec3<f32>` align=16 size=12, `@align(32)`).
// 5. Matrix-vector multiplication & swizzle type annotation.
func runWGSLKAT() uint64 {
	initKeywordPerfectHash()
	if kwCollisions != 0 {
		return 0xDEAD0001
	}

	const katShader = `
/* outer /* inner nested */ comment */
struct LayoutTest {
    a: f32,
    b: vec3<f32>,
    @align(32) c: mat4x4<f32>,
};
@group(0) @binding(0) var<storage, read_write> nested: array<vec4<f32>>;
fn kat(m: mat4x4<f32>, v: vec4<f32>, x: u32) -> vec3<f32> {
    let ok: bool = x < 10u && x > 1u;
    let sh: u32 = x >> 2u;
    let r: vec4<f32> = m * v;
    let s: vec3<f32> = r.xyz;
    if (ok && sh > 0u) {
        return s;
    }
    return vec3<f32>(0.0);
}
`
	src := copyStringToSrcBuf(katShader)
	lexWGSL(src, &gLex)
	if gLex.Errors != 0 || gLex.CommentDepthMax != 2 {
		return 0xDEAD0002
	}
	// Must have split `>>` in `array<vec4<f32>>`
	if gLex.SplitShiftRight < 1 {
		return 0xDEAD0003
	}
	// Verify `x < 10u && x > 1u` remained TokLt / TokGt and `x >> 2u` remained TokShr
	ltCount, gtCount, shrCount := 0, 0, 0
	for i := 0; i < gLex.Count; i++ {
		switch gLex.Tokens[i].Kind {
		case TokLt:
			ltCount++
		case TokGt:
			gtCount++
		case TokShr:
			shrCount++
		}
	}
	if ltCount != 1 || gtCount != 2 || shrCount != 1 {
		return 0xDEAD0004
	}

	p := Parser{src: src, lex: &gLex, arena: &gArena}
	p.parseModule()
	if gArena.ParseErrors != 0 {
		return 0xDEAD0005
	}

	gTC.Reset(src, &gArena)
	gTC.checkModule()

	// Verify LayoutTest: a@0(4), b@16(12), c@32(64) -> total size 96, align 32
	if gArena.DeclCount < 1 {
		return 0xDEAD0006
	}
	st := gArena.Decls[0]
	if st.Kind != DeclStruct || st.StructAlign != 32 || st.StructSize != 96 {
		return 0xDEAD0007
	}
	f0 := gArena.Fields[gArena.Children[st.ListStart+0]]
	f1 := gArena.Fields[gArena.Children[st.ListStart+1]]
	f2 := gArena.Fields[gArena.Children[st.ListStart+2]]
	if f0.ByteOffset != 0 || f1.ByteOffset != 16 || f2.ByteOffset != 32 {
		return 0xDEAD0008
	}

	// Verify mat4x4*vec4 typed and .xyz swizzle checked
	if gTC.MatOpsTyped < 1 || gTC.SwizzleChecks < 1 {
		return 0xDEAD0009
	}
	return 0
}

func compileAndHashShader(src []byte, h *Fnv64a) uint32 {
	lexWGSL(src, &gLex)

	p := Parser{src: src, lex: &gLex, arena: &gArena}
	p.parseModule()

	gTC.Reset(src, &gArena)
	gTC.checkModule()

	h.WriteU32(uint32(gLex.Count))
	h.WriteU32(gLex.TemplatePairs)
	h.WriteU32(gLex.SplitShiftRight)
	h.WriteU32(gLex.CommentDepthMax)
	h.WriteU32(gLex.Errors)

	for i := 0; i < gLex.Count; i++ {
		tok := gLex.Tokens[i]
		h.WriteU32(uint32(tok.Kind) | (tok.Line << 8))
		if tok.Kind == TokIntLit || tok.Kind == TokUintLit {
			h.WriteU64(tok.UintVal)
		} else if tok.Kind == TokFloatLit || tok.Kind == TokHalfLit {
			h.WriteU64(math.Float64bits(tok.FloatVal))
		}
	}

	h.WriteU32(uint32(gArena.DeclCount))
	h.WriteU32(uint32(gArena.StmtCount))
	h.WriteU32(uint32(gArena.ExprCount))
	h.WriteU32(uint32(gArena.TypeCount))
	h.WriteU32(uint32(gArena.AttrCount))
	h.WriteU32(gArena.ParseErrors)

	for i := int32(0); i < gArena.DeclCount; i++ {
		d := gArena.Decls[i]
		h.WriteU32(uint32(d.Kind) | (uint32(d.AddrSpace) << 8) | (uint32(d.AccessMode) << 16))
		h.WriteU32(d.StructSize)
		h.WriteU32(d.StructAlign)
		if d.Kind == DeclStruct {
			for f := int32(0); f < d.ListCount; f++ {
				fld := gArena.Fields[gArena.Children[d.ListStart+f]]
				h.WriteU32(fld.ByteOffset)
				h.WriteU32(fld.ByteSize)
				h.WriteU32(fld.ByteAlign)
			}
		}
	}

	for i := int32(0); i < gArena.ExprCount; i++ {
		e := gArena.Exprs[i]
		h.WriteU32(uint32(e.Kind) | (uint32(e.Op) << 8) | (uint32(e.InferredType) << 16) | (uint32(e.SwizzleLen) << 28))
	}

	h.WriteU32(gTC.AnnotatedCnt)
	h.WriteU32(gTC.LayoutBytes)
	h.WriteU32(gTC.SwizzleChecks)
	h.WriteU32(gTC.MatOpsTyped)
	return gLex.Errors + gArena.ParseErrors
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if errCode := runWGSLKAT(); errCode != 0 {
		return errCode
	}

	h := newFnv64a()
	var totalErrs uint32
	// Parse & type-annotate all 4 real-world WGSL shader modules across 2 passes
	for pass := 0; pass < 2; pass++ {
		for i := range corpusShaders {
			src := copyStringToSrcBuf(corpusShaders[i])
			totalErrs += compileAndHashShader(src, &h)
		}
	}

	// Parse & type-annotate 16 procedurally synthesized WGSL shader variants
	for v := uint32(0); v < 16; v++ {
		src := buildProceduralShader(v)
		totalErrs += compileAndHashShader(src, &h)
	}
	if totalErrs != 0 {
		return 0xDEAD1000 | uint64(totalErrs)
	}

	return h.Sum64()
}

func main() {}
