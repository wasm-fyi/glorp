package main

type TokenKind uint8

const (
	TokEOF TokenKind = iota
	TokError
	TokIdent
	TokIntLit
	TokUintLit
	TokFloatLit
	TokHalfLit

	// WGSL Keywords
	TokAlias
	TokBreak
	TokCase
	TokConst
	TokConstAssert
	TokContinue
	TokContinuing
	TokDefault
	TokDiagnostic
	TokDiscard
	TokElse
	TokEnable
	TokFalse
	TokFn
	TokFor
	TokIf
	TokLet
	TokLoop
	TokOverride
	TokRequires
	TokReturn
	TokStruct
	TokSwitch
	TokTrue
	TokVar
	TokWhile

	// Predeclared Types, Address Spaces, Access Modes
	TokBool
	TokF16
	TokF32
	TokI32
	TokU32
	TokVec2
	TokVec3
	TokVec4
	TokVec2f
	TokVec3f
	TokVec4f
	TokVec2i
	TokVec3i
	TokVec4i
	TokVec2u
	TokVec3u
	TokVec4u
	TokVec2h
	TokVec3h
	TokVec4h
	TokMat2x2
	TokMat2x3
	TokMat2x4
	TokMat3x2
	TokMat3x3
	TokMat3x4
	TokMat4x2
	TokMat4x3
	TokMat4x4
	TokMat2x2f
	TokMat3x3f
	TokMat4x4f
	TokArray
	TokPtr
	TokAtomic
	TokBitcast
	TokSampler
	TokSamplerComparison
	TokTexture1d
	TokTexture2d
	TokTexture2dArray
	TokTexture3d
	TokTextureCube
	TokTextureCubeArray
	TokTextureMultisampled2d
	TokTextureStorage2d
	TokTextureDepth2d
	TokTextureDepthCube
	TokUniform
	TokStorage
	TokWorkgroup
	TokPrivate
	TokFunction
	TokRead
	TokWrite
	TokReadWrite

	// Punctuation & Operators
	TokLParen        // (
	TokRParen        // )
	TokLBrace        // {
	TokRBrace        // }
	TokLBracket      // [
	TokRBracket      // ]
	TokLt            // <
	TokGt            // >
	TokTemplateStart // < (disambiguated template list start)
	TokTemplateEnd   // > (disambiguated template list end)
	TokComma         // ,
	TokDot           // .
	TokSemicolon     // ;
	TokColon         // :
	TokAt            // @
	TokArrow         // ->
	TokAssign        // =
	TokPlusAssign    // +=
	TokMinusAssign   // -=
	TokStarAssign    // *=
	TokSlashAssign   // /=
	TokPercentAssign // %=
	TokAndAssign     // &=
	TokOrAssign      // |=
	TokXorAssign     // ^=
	TokShlAssign     // <<=
	TokShrAssign     // >>=
	TokPlus          // +
	TokMinus         // -
	TokStar          // *
	TokSlash         // /
	TokPercent       // %
	TokAmp           // &
	TokPipe          // |
	TokCaret         // ^
	TokTilde         // ~
	TokBang          // !
	TokAndAnd        // &&
	TokOrOr          // ||
	TokEqEq          // ==
	TokBangEq        // !=
	TokLe            // <=
	TokGe            // >=
	TokShl           // <<
	TokShr           // >>
	TokPlusPlus      // ++
	TokMinusMinus    // --
	TokUnderscore    // _
)

type Token struct {
	Kind     TokenKind
	Start    uint32
	End      uint32
	Line     uint32
	UintVal  uint64
	FloatVal float64
}

func (k TokenKind) CanPrecedeTemplate() bool {
	if k == TokIdent || k == TokVar || k == TokBitcast {
		return true
	}
	return k >= TokBool && k <= TokReadWrite
}

func (k TokenKind) IsPredeclaredType() bool {
	return k >= TokBool && k <= TokTextureDepthCube
}

func (k TokenKind) IsAssignOp() bool {
	return k >= TokAssign && k <= TokShrAssign
}

const (
	kwPerfectHashSeed = uint32(424)
	kwPerfectHashSize = 512
	kwPerfectHashMask = kwPerfectHashSize - 1
)

type kwEntry struct {
	text string
	kind TokenKind
}

var kwTable [kwPerfectHashSize]kwEntry
var kwTableReady bool
var kwCollisions uint32

var allWGSLKeywords = [...]kwEntry{
	{"alias", TokAlias},
	{"break", TokBreak},
	{"case", TokCase},
	{"const", TokConst},
	{"const_assert", TokConstAssert},
	{"continue", TokContinue},
	{"continuing", TokContinuing},
	{"default", TokDefault},
	{"diagnostic", TokDiagnostic},
	{"discard", TokDiscard},
	{"else", TokElse},
	{"enable", TokEnable},
	{"false", TokFalse},
	{"fn", TokFn},
	{"for", TokFor},
	{"if", TokIf},
	{"let", TokLet},
	{"loop", TokLoop},
	{"override", TokOverride},
	{"requires", TokRequires},
	{"return", TokReturn},
	{"struct", TokStruct},
	{"switch", TokSwitch},
	{"true", TokTrue},
	{"var", TokVar},
	{"while", TokWhile},
	{"bool", TokBool},
	{"f16", TokF16},
	{"f32", TokF32},
	{"i32", TokI32},
	{"u32", TokU32},
	{"vec2", TokVec2},
	{"vec3", TokVec3},
	{"vec4", TokVec4},
	{"vec2f", TokVec2f},
	{"vec3f", TokVec3f},
	{"vec4f", TokVec4f},
	{"vec2i", TokVec2i},
	{"vec3i", TokVec3i},
	{"vec4i", TokVec4i},
	{"vec2u", TokVec2u},
	{"vec3u", TokVec3u},
	{"vec4u", TokVec4u},
	{"vec2h", TokVec2h},
	{"vec3h", TokVec3h},
	{"vec4h", TokVec4h},
	{"mat2x2", TokMat2x2},
	{"mat2x3", TokMat2x3},
	{"mat2x4", TokMat2x4},
	{"mat3x2", TokMat3x2},
	{"mat3x3", TokMat3x3},
	{"mat3x4", TokMat3x4},
	{"mat4x2", TokMat4x2},
	{"mat4x3", TokMat4x3},
	{"mat4x4", TokMat4x4},
	{"mat2x2f", TokMat2x2f},
	{"mat3x3f", TokMat3x3f},
	{"mat4x4f", TokMat4x4f},
	{"array", TokArray},
	{"ptr", TokPtr},
	{"atomic", TokAtomic},
	{"bitcast", TokBitcast},
	{"sampler", TokSampler},
	{"sampler_comparison", TokSamplerComparison},
	{"texture_1d", TokTexture1d},
	{"texture_2d", TokTexture2d},
	{"texture_2d_array", TokTexture2dArray},
	{"texture_3d", TokTexture3d},
	{"texture_cube", TokTextureCube},
	{"texture_cube_array", TokTextureCubeArray},
	{"texture_multisampled_2d", TokTextureMultisampled2d},
	{"texture_storage_2d", TokTextureStorage2d},
	{"texture_depth_2d", TokTextureDepth2d},
	{"texture_depth_cube", TokTextureDepthCube},
	{"uniform", TokUniform},
	{"storage", TokStorage},
	{"workgroup", TokWorkgroup},
	{"private", TokPrivate},
	{"function", TokFunction},
	{"read", TokRead},
	{"write", TokWrite},
	{"read_write", TokReadWrite},
}

func kwHashBytes(src []byte, start, end uint32) uint32 {
	h := kwPerfectHashSeed
	for i := start; i < end; i++ {
		h ^= uint32(src[i])
		h *= 0x01000193
	}
	return (h ^ (h >> 15)) & kwPerfectHashMask
}

func kwHashString(s string) uint32 {
	h := kwPerfectHashSeed
	for i := 0; i < len(s); i++ {
		h ^= uint32(s[i])
		h *= 0x01000193
	}
	return (h ^ (h >> 15)) & kwPerfectHashMask
}

func initKeywordPerfectHash() {
	if kwTableReady {
		return
	}
	kwCollisions = 0
	for i := range kwTable {
		kwTable[i] = kwEntry{}
	}
	for i := range allWGSLKeywords {
		e := allWGSLKeywords[i]
		slot := kwHashString(e.text)
		if kwTable[slot].kind != TokEOF {
			kwCollisions++
		}
		kwTable[slot] = e
	}
	kwTableReady = true
}

func lookupKeyword(src []byte, start, end uint32) TokenKind {
	n := end - start
	if n == 1 && src[start] == '_' {
		return TokUnderscore
	}
	if n < 2 || n > 24 {
		return TokIdent
	}
	slot := kwHashBytes(src, start, end)
	e := kwTable[slot]
	if e.kind == TokEOF || uint32(len(e.text)) != n {
		return TokIdent
	}
	for i := uint32(0); i < n; i++ {
		if src[start+i] != e.text[i] {
			return TokIdent
		}
	}
	return e.kind
}
