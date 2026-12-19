package main

const (
	MaxDynTypes = 512
	MaxSymbols  = 1024
	MaxScopes   = 64
)

type DynTypeKind uint8

const (
	DynStruct DynTypeKind = iota + 1
	DynArray
	DynPtr
)

type DynTypeInfo struct {
	Kind      DynTypeKind
	DeclIdx   int32  // for DynStruct
	ElemType  TypeId // for DynArray / DynPtr
	ArrayLen  uint32 // 0 = runtime-sized array
	ByteSize  uint32
	ByteAlign uint32
}

type Symbol struct {
	NameStart uint32
	NameEnd   uint32
	Type      TypeId
	DeclIdx   int32
	Scope     int32
	IsFunc    bool
	IsAlias   bool
}

type TypeChecker struct {
	src           []byte
	arena         *AstArena
	dynTypes      [MaxDynTypes]DynTypeInfo
	dynCount      int32
	symbols       [MaxSymbols]Symbol
	symCount      int32
	scopeMarks    [MaxScopes]int32
	scopeDepth    int32
	AnnotatedCnt  uint32
	LayoutBytes   uint32
	SwizzleChecks uint32
	MatOpsTyped   uint32
	Errors        uint32
}

var gTC TypeChecker

func (tc *TypeChecker) Reset(src []byte, arena *AstArena) {
	tc.src = src
	tc.arena = arena
	tc.dynCount = 0
	tc.symCount = 0
	tc.scopeDepth = 0
	tc.AnnotatedCnt = 0
	tc.LayoutBytes = 0
	tc.SwizzleChecks = 0
	tc.MatOpsTyped = 0
	tc.Errors = 0
}

func (tc *TypeChecker) enterScope() {
	if tc.scopeDepth < MaxScopes {
		tc.scopeMarks[tc.scopeDepth] = tc.symCount
		tc.scopeDepth++
	}
}

func (tc *TypeChecker) leaveScope() {
	if tc.scopeDepth > 0 {
		tc.scopeDepth--
		tc.symCount = tc.scopeMarks[tc.scopeDepth]
	}
}

func (tc *TypeChecker) define(start, end uint32, ty TypeId, declIdx int32, isFunc, isAlias bool) {
	if tc.symCount >= MaxSymbols {
		return
	}
	tc.symbols[tc.symCount] = Symbol{
		NameStart: start,
		NameEnd:   end,
		Type:      ty,
		DeclIdx:   declIdx,
		Scope:     tc.scopeDepth,
		IsFunc:    isFunc,
		IsAlias:   isAlias,
	}
	tc.symCount++
}

func (tc *TypeChecker) spanEq(aStart, aEnd, bStart, bEnd uint32) bool {
	if aEnd-aStart != bEnd-bStart {
		return false
	}
	n := aEnd - aStart
	for i := uint32(0); i < n; i++ {
		if tc.src[aStart+i] != tc.src[bStart+i] {
			return false
		}
	}
	return true
}

func (tc *TypeChecker) spanEqLit(start, end uint32, lit string) bool {
	if int(end-start) != len(lit) {
		return false
	}
	for i := 0; i < len(lit); i++ {
		if tc.src[start+uint32(i)] != lit[i] {
			return false
		}
	}
	return true
}

func (tc *TypeChecker) lookup(start, end uint32) (Symbol, bool) {
	for i := tc.symCount - 1; i >= 0; i-- {
		s := tc.symbols[i]
		if tc.spanEq(s.NameStart, s.NameEnd, start, end) {
			return s, true
		}
	}
	return Symbol{}, false
}

func (tc *TypeChecker) addDynType(info DynTypeInfo) TypeId {
	if tc.dynCount >= MaxDynTypes {
		return TypeUnknown
	}
	id := TypeDynamicStart + TypeId(tc.dynCount)
	tc.dynTypes[tc.dynCount] = info
	tc.dynCount++
	return id
}

func (tc *TypeChecker) getDynType(id TypeId) (DynTypeInfo, bool) {
	if id < TypeDynamicStart {
		return DynTypeInfo{}, false
	}
	idx := int32(id - TypeDynamicStart)
	if idx < 0 || idx >= tc.dynCount {
		return DynTypeInfo{}, false
	}
	return tc.dynTypes[idx], true
}

func roundUp(val, align uint32) uint32 {
	if align <= 1 {
		return val
	}
	return (val + align - 1) &^ (align - 1)
}

// WGSL spec §13.4.1 Alignment and Size of Types
func (tc *TypeChecker) typeLayout(id TypeId) (align, size uint32) {
	switch id {
	case TypeBool, TypeI32, TypeU32, TypeF32, TypeAtomicU32, TypeAtomicI32:
		return 4, 4
	case TypeF16:
		return 2, 2
	case TypeVec2F32, TypeVec2I32, TypeVec2U32, TypeVec2Bool:
		return 8, 8
	case TypeVec2F16:
		return 4, 4
	case TypeVec3F32, TypeVec3I32, TypeVec3U32, TypeVec3Bool:
		return 16, 12 // WGSL vec3<f32> has align 16, size 12!
	case TypeVec3F16:
		return 8, 6
	case TypeVec4F32, TypeVec4I32, TypeVec4U32, TypeVec4Bool:
		return 16, 16
	case TypeVec4F16:
		return 8, 8
	case TypeMat2x2F32:
		return 8, 16
	case TypeMat2x3F32:
		return 16, 32
	case TypeMat2x4F32:
		return 16, 32
	case TypeMat3x2F32:
		return 8, 24
	case TypeMat3x3F32:
		return 16, 48
	case TypeMat3x4F32:
		return 16, 48
	case TypeMat4x2F32:
		return 8, 32
	case TypeMat4x3F32:
		return 16, 64
	case TypeMat4x4F32:
		return 16, 64
	case TypeMat2x2F16:
		return 4, 8
	case TypeMat3x3F16:
		return 8, 24
	case TypeMat4x4F16:
		return 8, 32
	default:
		if dt, ok := tc.getDynType(id); ok {
			return dt.ByteAlign, dt.ByteSize
		}
		return 4, 4
	}
}

func makeVecType(lanes int, elem TypeId) TypeId {
	switch elem {
	case TypeF32, TypeAbstractFloat:
		switch lanes {
		case 2:
			return TypeVec2F32
		case 3:
			return TypeVec3F32
		case 4:
			return TypeVec4F32
		}
	case TypeF16:
		switch lanes {
		case 2:
			return TypeVec2F16
		case 3:
			return TypeVec3F16
		case 4:
			return TypeVec4F16
		}
	case TypeI32, TypeAbstractInt:
		switch lanes {
		case 2:
			return TypeVec2I32
		case 3:
			return TypeVec3I32
		case 4:
			return TypeVec4I32
		}
	case TypeU32:
		switch lanes {
		case 2:
			return TypeVec2U32
		case 3:
			return TypeVec3U32
		case 4:
			return TypeVec4U32
		}
	case TypeBool:
		switch lanes {
		case 2:
			return TypeVec2Bool
		case 3:
			return TypeVec3Bool
		case 4:
			return TypeVec4Bool
		}
	}
	return TypeUnknown
}

func vecInfo(id TypeId) (lanes int, elem TypeId, ok bool) {
	switch id {
	case TypeVec2F32:
		return 2, TypeF32, true
	case TypeVec3F32:
		return 3, TypeF32, true
	case TypeVec4F32:
		return 4, TypeF32, true
	case TypeVec2F16:
		return 2, TypeF16, true
	case TypeVec3F16:
		return 3, TypeF16, true
	case TypeVec4F16:
		return 4, TypeF16, true
	case TypeVec2I32:
		return 2, TypeI32, true
	case TypeVec3I32:
		return 3, TypeI32, true
	case TypeVec4I32:
		return 4, TypeI32, true
	case TypeVec2U32:
		return 2, TypeU32, true
	case TypeVec3U32:
		return 3, TypeU32, true
	case TypeVec4U32:
		return 4, TypeU32, true
	case TypeVec2Bool:
		return 2, TypeBool, true
	case TypeVec3Bool:
		return 3, TypeBool, true
	case TypeVec4Bool:
		return 4, TypeBool, true
	}
	return 0, TypeUnknown, false
}

func matInfo(id TypeId) (cols, rows int, elem TypeId, ok bool) {
	switch id {
	case TypeMat2x2F32:
		return 2, 2, TypeF32, true
	case TypeMat2x3F32:
		return 2, 3, TypeF32, true
	case TypeMat2x4F32:
		return 2, 4, TypeF32, true
	case TypeMat3x2F32:
		return 3, 2, TypeF32, true
	case TypeMat3x3F32:
		return 3, 3, TypeF32, true
	case TypeMat3x4F32:
		return 3, 4, TypeF32, true
	case TypeMat4x2F32:
		return 4, 2, TypeF32, true
	case TypeMat4x3F32:
		return 4, 3, TypeF32, true
	case TypeMat4x4F32:
		return 4, 4, TypeF32, true
	case TypeMat2x2F16:
		return 2, 2, TypeF16, true
	case TypeMat3x3F16:
		return 3, 3, TypeF16, true
	case TypeMat4x4F16:
		return 4, 4, TypeF16, true
	}
	return 0, 0, TypeUnknown, false
}

func makeMatType(cols, rows int, elem TypeId) TypeId {
	if elem == TypeF16 {
		if cols == 2 && rows == 2 {
			return TypeMat2x2F16
		}
		if cols == 3 && rows == 3 {
			return TypeMat3x3F16
		}
		if cols == 4 && rows == 4 {
			return TypeMat4x4F16
		}
		return TypeMat4x4F16
	}
	switch cols {
	case 2:
		switch rows {
		case 2:
			return TypeMat2x2F32
		case 3:
			return TypeMat2x3F32
		case 4:
			return TypeMat2x4F32
		}
	case 3:
		switch rows {
		case 2:
			return TypeMat3x2F32
		case 3:
			return TypeMat3x3F32
		case 4:
			return TypeMat3x4F32
		}
	case 4:
		switch rows {
		case 2:
			return TypeMat4x2F32
		case 3:
			return TypeMat4x3F32
		case 4:
			return TypeMat4x4F32
		}
	}
	return TypeUnknown
}

func (tc *TypeChecker) evalConstUint(exprId int32) (uint32, bool) {
	if exprId < 0 || exprId >= tc.arena.ExprCount {
		return 0, false
	}
	e := tc.arena.Exprs[exprId]
	switch e.Kind {
	case ExprIntLit, ExprUintLit:
		return uint32(e.UintVal), true
	case ExprParen:
		return tc.evalConstUint(e.LHS)
	case ExprIdent:
		if sym, ok := tc.lookup(e.NameStart, e.NameEnd); ok && sym.DeclIdx >= 0 {
			d := tc.arena.Decls[sym.DeclIdx]
			if d.Kind == DeclGlobalConst || d.Kind == DeclOverride {
				return tc.evalConstUint(d.InitExpr)
			}
		}
	case ExprBinary:
		a, oka := tc.evalConstUint(e.LHS)
		b, okb := tc.evalConstUint(e.RHS)
		if oka && okb {
			switch e.Op {
			case TokPlus:
				return a + b, true
			case TokMinus:
				return a - b, true
			case TokStar:
				return a * b, true
			case TokSlash:
				if b != 0 {
					return a / b, true
				}
			case TokShl:
				return a << (b & 31), true
			case TokShr:
				return a >> (b & 31), true
			}
		}
	}
	return 0, false
}

func (tc *TypeChecker) resolveTypeNode(typeIdx int32) TypeId {
	if typeIdx < 0 || typeIdx >= tc.arena.TypeCount {
		return TypeUnknown
	}
	tn := &tc.arena.Types[typeIdx]
	if tn.Resolved != TypeUnknown {
		return tn.Resolved
	}

	var res TypeId
	switch tn.BaseKind {
	case TokBool:
		res = TypeBool
	case TokI32:
		res = TypeI32
	case TokU32:
		res = TypeU32
	case TokF32:
		res = TypeF32
	case TokF16:
		res = TypeF16
	case TokVec2f:
		res = TypeVec2F32
	case TokVec3f:
		res = TypeVec3F32
	case TokVec4f:
		res = TypeVec4F32
	case TokVec2i:
		res = TypeVec2I32
	case TokVec3i:
		res = TypeVec3I32
	case TokVec4i:
		res = TypeVec4I32
	case TokVec2u:
		res = TypeVec2U32
	case TokVec3u:
		res = TypeVec3U32
	case TokVec4u:
		res = TypeVec4U32
	case TokVec2h:
		res = TypeVec2F16
	case TokVec3h:
		res = TypeVec3F16
	case TokVec4h:
		res = TypeVec4F16
	case TokVec2, TokVec3, TokVec4:
		lanes := 2
		if tn.BaseKind == TokVec3 {
			lanes = 3
		} else if tn.BaseKind == TokVec4 {
			lanes = 4
		}
		elem := TypeF32
		if tn.TmplArgsCount > 0 {
			elem = tc.resolveTypeNode(tc.arena.Children[tn.TmplArgsStart])
		}
		res = makeVecType(lanes, elem)
	case TokMat2x2f:
		res = TypeMat2x2F32
	case TokMat3x3f:
		res = TypeMat3x3F32
	case TokMat4x4f:
		res = TypeMat4x4F32
	case TokMat2x2, TokMat2x3, TokMat2x4, TokMat3x2, TokMat3x3, TokMat3x4, TokMat4x2, TokMat4x3, TokMat4x4:
		elem := TypeF32
		if tn.TmplArgsCount > 0 {
			elem = tc.resolveTypeNode(tc.arena.Children[tn.TmplArgsStart])
		}
		cols, rows := 4, 4
		switch tn.BaseKind {
		case TokMat2x2:
			cols, rows = 2, 2
		case TokMat2x3:
			cols, rows = 2, 3
		case TokMat2x4:
			cols, rows = 2, 4
		case TokMat3x2:
			cols, rows = 3, 2
		case TokMat3x3:
			cols, rows = 3, 3
		case TokMat3x4:
			cols, rows = 3, 4
		case TokMat4x2:
			cols, rows = 4, 2
		case TokMat4x3:
			cols, rows = 4, 3
		case TokMat4x4:
			cols, rows = 4, 4
		}
		res = makeMatType(cols, rows, elem)
	case TokSampler:
		res = TypeSampler
	case TokSamplerComparison:
		res = TypeSamplerComparison
	case TokTexture1d:
		res = TypeTexture1D
	case TokTexture2d:
		res = TypeTexture2D
	case TokTexture2dArray:
		res = TypeTexture2DArray
	case TokTexture3d:
		res = TypeTexture3D
	case TokTextureCube:
		res = TypeTextureCube
	case TokTextureCubeArray:
		res = TypeTextureCubeArray
	case TokTextureStorage2d:
		res = TypeTextureStorage2D
	case TokTextureDepth2d:
		res = TypeTextureDepth2D
	case TokTextureDepthCube:
		res = TypeTextureDepthCube
	case TokAtomic:
		elem := TypeU32
		if tn.TmplArgsCount > 0 {
			elem = tc.resolveTypeNode(tc.arena.Children[tn.TmplArgsStart])
		}
		if elem == TypeI32 {
			res = TypeAtomicI32
		} else {
			res = TypeAtomicU32
		}
	case TokArray:
		elem := TypeF32
		if tn.TmplArgsCount > 0 {
			elem = tc.resolveTypeNode(tc.arena.Children[tn.TmplArgsStart])
		}
		arrLen := uint32(0)
		if tn.ArrayLenExpr >= 0 {
			if v, ok := tc.evalConstUint(tn.ArrayLenExpr); ok {
				arrLen = v
			}
		}
		eAlign, eSize := tc.typeLayout(elem)
		stride := roundUp(eSize, eAlign)
		totalSize := stride * arrLen
		if arrLen == 0 {
			totalSize = stride
		}
		res = tc.addDynType(DynTypeInfo{
			Kind:      DynArray,
			ElemType:  elem,
			ArrayLen:  arrLen,
			ByteAlign: eAlign,
			ByteSize:  totalSize,
		})
	case TokPtr:
		elem := TypeF32
		if tn.TmplArgsCount > 0 {
			elem = tc.resolveTypeNode(tc.arena.Children[tn.TmplArgsStart])
		}
		res = tc.addDynType(DynTypeInfo{
			Kind:      DynPtr,
			ElemType:  elem,
			ByteAlign: 4,
			ByteSize:  4,
		})
	default:
		// User-defined struct or alias
		if sym, ok := tc.lookup(tn.NameStart, tn.NameEnd); ok {
			res = sym.Type
		} else {
			res = TypeUnknown
		}
	}
	tn.Resolved = res
	return res
}

func (tc *TypeChecker) checkModule() {
	tc.enterScope()

	// Pass 1: Register structs, aliases, global consts/overrides, global vars, and function signatures
	for i := int32(0); i < tc.arena.DeclCount; i++ {
		d := &tc.arena.Decls[i]
		switch d.Kind {
		case DeclAlias:
			ty := tc.resolveTypeNode(d.TypeNode)
			tc.define(d.NameStart, d.NameEnd, ty, i, false, true)
		case DeclStruct:
			sid := tc.addDynType(DynTypeInfo{
				Kind:      DynStruct,
				DeclIdx:   i,
				ByteAlign: 1,
				ByteSize:  0,
			})
			d.StructTypeId = sid
			tc.define(d.NameStart, d.NameEnd, sid, i, false, false)
			tc.layoutStruct(i, sid)
		case DeclGlobalConst, DeclOverride:
			ty := TypeUnknown
			if d.TypeNode >= 0 {
				ty = tc.resolveTypeNode(d.TypeNode)
			}
			if d.InitExpr >= 0 {
				inferred := tc.checkExpr(d.InitExpr)
				if ty == TypeUnknown {
					ty = inferred
				}
			}
			tc.define(d.NameStart, d.NameEnd, ty, i, false, false)
		case DeclGlobalVar:
			ty := TypeUnknown
			if d.TypeNode >= 0 {
				ty = tc.resolveTypeNode(d.TypeNode)
			}
			if d.InitExpr >= 0 {
				inferred := tc.checkExpr(d.InitExpr)
				if ty == TypeUnknown {
					ty = inferred
				}
			}
			tc.define(d.NameStart, d.NameEnd, ty, i, false, false)
		case DeclFunc:
			retTy := TypeVoid
			if d.TypeNode >= 0 {
				retTy = tc.resolveTypeNode(d.TypeNode)
			}
			tc.define(d.NameStart, d.NameEnd, retTy, i, true, false)
		}
	}

	// Pass 2: Type-check function bodies and const_asserts
	for i := int32(0); i < tc.arena.DeclCount; i++ {
		d := &tc.arena.Decls[i]
		switch d.Kind {
		case DeclConstAssert:
			if d.InitExpr >= 0 {
				tc.checkExpr(d.InitExpr)
			}
		case DeclFunc:
			tc.enterScope()
			for p := int32(0); p < d.ListCount; p++ {
				pid := tc.arena.Children[d.ListStart+p]
				param := tc.arena.Params[pid]
				pty := tc.resolveTypeNode(param.TypeNode)
				tc.define(param.NameStart, param.NameEnd, pty, -1, false, false)
			}
			if d.BodyStmt >= 0 {
				tc.checkStmt(d.BodyStmt)
			}
			tc.leaveScope()
		}
	}

	tc.leaveScope()
}

func (tc *TypeChecker) layoutStruct(declIdx int32, sid TypeId) {
	d := &tc.arena.Decls[declIdx]
	offset := uint32(0)
	maxAlign := uint32(1)
	for f := int32(0); f < d.ListCount; f++ {
		fid := tc.arena.Children[d.ListStart+f]
		field := &tc.arena.Fields[fid]
		fty := tc.resolveTypeNode(field.TypeNode)
		fAlign, fSize := tc.typeLayout(fty)
		// Apply @align(N) and @size(N) field attributes
		for a := int32(0); a < field.AttrsCount; a++ {
			aid := tc.arena.Children[field.AttrsStart+a]
			attr := tc.arena.Attrs[aid]
			if attr.Kind == AttrAlign && attr.ArgsCount > 0 {
				if v, ok := tc.evalConstUint(tc.arena.Children[attr.ArgsStart]); ok && v > fAlign {
					fAlign = v
				}
			} else if attr.Kind == AttrSize && attr.ArgsCount > 0 {
				if v, ok := tc.evalConstUint(tc.arena.Children[attr.ArgsStart]); ok && v > fSize {
					fSize = v
				}
			}
		}
		offset = roundUp(offset, fAlign)
		field.ByteOffset = offset
		field.ByteSize = fSize
		field.ByteAlign = fAlign
		offset += fSize
		if fAlign > maxAlign {
			maxAlign = fAlign
		}
	}
	totalSize := roundUp(offset, maxAlign)
	d.StructAlign = maxAlign
	d.StructSize = totalSize
	tc.LayoutBytes += totalSize
	if sid >= TypeDynamicStart {
		idx := int32(sid - TypeDynamicStart)
		tc.dynTypes[idx].ByteAlign = maxAlign
		tc.dynTypes[idx].ByteSize = totalSize
	}
}

func (tc *TypeChecker) checkStmt(stmtId int32) {
	if stmtId < 0 || stmtId >= tc.arena.StmtCount {
		return
	}
	s := tc.arena.Stmts[stmtId]
	switch s.Kind {
	case StmtBlock:
		tc.enterScope()
		for i := int32(0); i < s.ListCount; i++ {
			tc.checkStmt(tc.arena.Children[s.ListStart+i])
		}
		tc.leaveScope()
	case StmtVar, StmtLet, StmtConst:
		ty := TypeUnknown
		if s.TypeNode >= 0 {
			ty = tc.resolveTypeNode(s.TypeNode)
		}
		if s.ExprA >= 0 {
			initTy := tc.checkExpr(s.ExprA)
			if ty == TypeUnknown {
				ty = initTy
			}
		}
		tc.define(s.NameStart, s.NameEnd, ty, -1, false, false)
	case StmtReturn, StmtExpr, StmtPhony, StmtBreakIf, StmtIncDec:
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
	case StmtAssign:
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
		if s.ExprB >= 0 {
			tc.checkExpr(s.ExprB)
		}
	case StmtIf:
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
		if s.BodyA >= 0 {
			tc.checkStmt(s.BodyA)
		}
		if s.BodyB >= 0 {
			tc.checkStmt(s.BodyB)
		}
	case StmtWhile:
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
		if s.BodyA >= 0 {
			tc.checkStmt(s.BodyA)
		}
	case StmtFor:
		tc.enterScope()
		if s.ListCount >= 1 {
			initStmt := tc.arena.Children[s.ListStart]
			if initStmt >= 0 {
				tc.checkStmt(initStmt)
			}
		}
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
		if s.BodyB >= 0 {
			tc.checkStmt(s.BodyB)
		}
		if s.BodyA >= 0 {
			tc.checkStmt(s.BodyA)
		}
		tc.leaveScope()
	case StmtLoop:
		tc.enterScope()
		if s.BodyA >= 0 {
			tc.checkStmt(s.BodyA)
		}
		if s.BodyB >= 0 {
			tc.checkStmt(s.BodyB)
		}
		tc.leaveScope()
	case StmtSwitch:
		if s.ExprA >= 0 {
			tc.checkExpr(s.ExprA)
		}
		for i := int32(0); i < s.ListCount; i++ {
			cid := tc.arena.Children[s.ListStart+i]
			cs := tc.arena.Stmts[cid]
			for j := int32(0); j < cs.ListCount; j++ {
				tc.checkExpr(tc.arena.Children[cs.ListStart+j])
			}
			if cs.BodyA >= 0 {
				tc.checkStmt(cs.BodyA)
			}
		}
	}
}

func isSwizzleChar(c byte) (group uint8, ok bool) {
	switch c {
	case 'x', 'y', 'z', 'w':
		return 1, true
	case 'r', 'g', 'b', 'a':
		return 2, true
	}
	return 0, false
}

func (tc *TypeChecker) checkExpr(exprId int32) TypeId {
	if exprId < 0 || exprId >= tc.arena.ExprCount {
		return TypeUnknown
	}
	e := &tc.arena.Exprs[exprId]
	var ty TypeId

	switch e.Kind {
	case ExprIntLit:
		ty = TypeI32
	case ExprUintLit:
		ty = TypeU32
	case ExprFloatLit:
		ty = TypeF32
	case ExprHalfLit:
		ty = TypeF16
	case ExprBoolLit:
		ty = TypeBool
	case ExprParen:
		ty = tc.checkExpr(e.LHS)
	case ExprIdent:
		// Might be a predeclared short type name like vec3f / f32 / u32 (for constructor calls)
		switch e.Op {
		case TokF32:
			ty = TypeF32
		case TokF16:
			ty = TypeF16
		case TokI32:
			ty = TypeI32
		case TokU32:
			ty = TypeU32
		case TokBool:
			ty = TypeBool
		case TokVec2f:
			ty = TypeVec2F32
		case TokVec3f:
			ty = TypeVec3F32
		case TokVec4f:
			ty = TypeVec4F32
		case TokVec2u:
			ty = TypeVec2U32
		case TokVec3u:
			ty = TypeVec3U32
		case TokVec4u:
			ty = TypeVec4U32
		case TokVec2i:
			ty = TypeVec2I32
		case TokVec3i:
			ty = TypeVec3I32
		case TokVec4i:
			ty = TypeVec4I32
		case TokMat2x2f:
			ty = TypeMat2x2F32
		case TokMat3x3f:
			ty = TypeMat3x3F32
		case TokMat4x4f:
			ty = TypeMat4x4F32
		default:
			if sym, ok := tc.lookup(e.NameStart, e.NameEnd); ok {
				ty = sym.Type
			} else {
				ty = TypeUnknown
			}
		}
	case ExprUnary:
		sub := tc.checkExpr(e.LHS)
		switch e.Op {
		case TokBang:
			if lanes, _, ok := vecInfo(sub); ok {
				ty = makeVecType(lanes, TypeBool)
			} else {
				ty = TypeBool
			}
		case TokAmp:
			ty = tc.addDynType(DynTypeInfo{Kind: DynPtr, ElemType: sub, ByteAlign: 4, ByteSize: 4})
		case TokStar:
			if dt, ok := tc.getDynType(sub); ok && dt.Kind == DynPtr {
				ty = dt.ElemType
			} else {
				ty = sub
			}
		default:
			ty = sub
		}
	case ExprBinary:
		lt := tc.checkExpr(e.LHS)
		rt := tc.checkExpr(e.RHS)
		ty = tc.inferBinary(e.Op, lt, rt)
	case ExprTemplateCall:
		for i := int32(0); i < e.ArgsCount; i++ {
			tc.checkExpr(tc.arena.Children[e.ArgsStart+i])
		}
		ty = tc.resolveTypeNode(e.TypeNode)
	case ExprCall:
		var arg0, arg1 TypeId
		for i := int32(0); i < e.ArgsCount; i++ {
			at := tc.checkExpr(tc.arena.Children[e.ArgsStart+i])
			if i == 0 {
				arg0 = at
			} else if i == 1 {
				arg1 = at
			}
		}
		// Resolve callee: user function, struct constructor, short vector/matrix constructor, or WGSL builtin
		if e.LHS >= 0 {
			callee := tc.arena.Exprs[e.LHS]
			if callee.Kind == ExprIdent {
				if sym, ok := tc.lookup(callee.NameStart, callee.NameEnd); ok {
					ty = sym.Type
				} else {
					ty = tc.inferBuiltinCall(callee, e.ArgsCount, arg0, arg1)
				}
			} else {
				ty = tc.checkExpr(e.LHS)
			}
		}
	case ExprIndex:
		baseTy := tc.checkExpr(e.LHS)
		tc.checkExpr(e.RHS)
		if _, elem, ok := vecInfo(baseTy); ok {
			ty = elem
		} else if _, rows, elem, ok := matInfo(baseTy); ok {
			ty = makeVecType(rows, elem)
			tc.MatOpsTyped++
		} else if dt, ok := tc.getDynType(baseTy); ok && (dt.Kind == DynArray || dt.Kind == DynPtr) {
			ty = dt.ElemType
		} else {
			ty = TypeF32
		}
	case ExprMember:
		baseTy := tc.checkExpr(e.LHS)
		if dt, ok := tc.getDynType(baseTy); ok && dt.Kind == DynPtr {
			baseTy = dt.ElemType
		}
		// Check vector swizzle first
		if _, elem, ok := vecInfo(baseTy); ok {
			mlen := int(e.NameEnd - e.NameStart)
			if mlen >= 1 && mlen <= 4 {
				valid := true
				var grp uint8
				for k := 0; k < mlen; k++ {
					g, okc := isSwizzleChar(tc.src[e.NameStart+uint32(k)])
					if !okc || (grp != 0 && grp != g) {
						valid = false
						break
					}
					grp = g
				}
				if valid {
					e.SwizzleLen = uint8(mlen)
					tc.SwizzleChecks++
					if mlen == 1 {
						ty = elem
					} else {
						ty = makeVecType(mlen, elem)
					}
				}
			}
		} else if dt, ok := tc.getDynType(baseTy); ok && dt.Kind == DynStruct {
			d := tc.arena.Decls[dt.DeclIdx]
			for f := int32(0); f < d.ListCount; f++ {
				fid := tc.arena.Children[d.ListStart+f]
				field := tc.arena.Fields[fid]
				if tc.spanEq(field.NameStart, field.NameEnd, e.NameStart, e.NameEnd) {
					ty = tc.resolveTypeNode(field.TypeNode)
					break
				}
			}
		}
	}

	e.InferredType = ty
	if ty != TypeUnknown {
		tc.AnnotatedCnt++
	}
	return ty
}

func (tc *TypeChecker) inferBinary(op TokenKind, lt, rt TypeId) TypeId {
	switch op {
	case TokAndAnd, TokOrOr:
		return TypeBool
	case TokEqEq, TokBangEq, TokLt, TokLe, TokGt, TokGe:
		if lanes, _, ok := vecInfo(lt); ok {
			return makeVecType(lanes, TypeBool)
		}
		if lanes, _, ok := vecInfo(rt); ok {
			return makeVecType(lanes, TypeBool)
		}
		return TypeBool
	case TokStar:
		// Matrix * Vector, Vector * Matrix, Matrix * Matrix
		_, lr, le, lok := matInfo(lt)
		rc, _, re, rok := matInfo(rt)
		if lok && rok {
			tc.MatOpsTyped++
			return makeMatType(rc, lr, le)
		}
		if lok {
			if _, _, vok := vecInfo(rt); vok {
				tc.MatOpsTyped++
				return makeVecType(lr, le)
			}
			tc.MatOpsTyped++
			return lt
		}
		if rok {
			if _, _, vok := vecInfo(lt); vok {
				tc.MatOpsTyped++
				return makeVecType(rc, re)
			}
			tc.MatOpsTyped++
			return rt
		}
		// Vector * Scalar or Scalar * Vector
		if _, _, vok := vecInfo(lt); vok {
			return lt
		}
		if _, _, vok := vecInfo(rt); vok {
			return rt
		}
		if lt != TypeUnknown {
			return lt
		}
		return rt
	default:
		if _, _, vok := vecInfo(lt); vok {
			return lt
		}
		if _, _, vok := vecInfo(rt); vok {
			return rt
		}
		if _, _, _, mok := matInfo(lt); mok {
			tc.MatOpsTyped++
			return lt
		}
		if lt != TypeUnknown {
			return lt
		}
		return rt
	}
}

func (tc *TypeChecker) inferBuiltinCall(callee ExprNode, argc int32, arg0, arg1 TypeId) TypeId {
	// Predeclared type constructors without template args: f32(x), u32(x), vec3f(...)
	switch callee.Op {
	case TokF32:
		return TypeF32
	case TokF16:
		return TypeF16
	case TokI32:
		return TypeI32
	case TokU32:
		return TypeU32
	case TokBool:
		return TypeBool
	case TokVec2f:
		return TypeVec2F32
	case TokVec3f:
		return TypeVec3F32
	case TokVec4f:
		return TypeVec4F32
	case TokVec2u:
		return TypeVec2U32
	case TokVec3u:
		return TypeVec3U32
	case TokVec4u:
		return TypeVec4U32
	case TokVec2i:
		return TypeVec2I32
	case TokVec3i:
		return TypeVec3I32
	case TokVec4i:
		return TypeVec4I32
	case TokMat2x2f:
		return TypeMat2x2F32
	case TokMat3x3f:
		return TypeMat3x3F32
	case TokMat4x4f:
		return TypeMat4x4F32
	case TokVec2, TokVec3, TokVec4:
		lanes := 2
		if callee.Op == TokVec3 {
			lanes = 3
		} else if callee.Op == TokVec4 {
			lanes = 4
		}
		elem := TypeF32
		if argc > 0 {
			if _, e, ok := vecInfo(arg0); ok {
				elem = e
			} else if arg0 != TypeUnknown {
				elem = arg0
			}
		}
		return makeVecType(lanes, elem)
	}

	s, e := callee.NameStart, callee.NameEnd
	firstArg := TypeF32
	if argc > 0 && arg0 != TypeUnknown {
		firstArg = arg0
	}

	switch {
	case tc.spanEqLit(s, e, "dot"), tc.spanEqLit(s, e, "length"), tc.spanEqLit(s, e, "distance"):
		if _, elem, ok := vecInfo(firstArg); ok {
			return elem
		}
		return TypeF32
	case tc.spanEqLit(s, e, "determinant"):
		tc.MatOpsTyped++
		return TypeF32
	case tc.spanEqLit(s, e, "transpose"):
		if cols, rows, elem, ok := matInfo(firstArg); ok {
			tc.MatOpsTyped++
			return makeMatType(rows, cols, elem)
		}
		return firstArg
	case tc.spanEqLit(s, e, "cross"):
		return TypeVec3F32
	case tc.spanEqLit(s, e, "textureSample"), tc.spanEqLit(s, e, "textureSampleLevel"),
		tc.spanEqLit(s, e, "textureLoad"), tc.spanEqLit(s, e, "textureSampleBias"):
		return TypeVec4F32
	case tc.spanEqLit(s, e, "textureSampleCompare"), tc.spanEqLit(s, e, "textureSampleCompareLevel"):
		return TypeF32
	case tc.spanEqLit(s, e, "textureDimensions"):
		return TypeVec2U32
	case tc.spanEqLit(s, e, "arrayLength"):
		return TypeU32
	case tc.spanEqLit(s, e, "atomicAdd"), tc.spanEqLit(s, e, "atomicSub"),
		tc.spanEqLit(s, e, "atomicMax"), tc.spanEqLit(s, e, "atomicMin"),
		tc.spanEqLit(s, e, "atomicLoad"), tc.spanEqLit(s, e, "atomicExchange"):
		return TypeU32
	case tc.spanEqLit(s, e, "workgroupBarrier"), tc.spanEqLit(s, e, "storageBarrier"),
		tc.spanEqLit(s, e, "textureStore"), tc.spanEqLit(s, e, "atomicStore"):
		return TypeVoid
	case tc.spanEqLit(s, e, "select"):
		if argc >= 2 && arg1 != TypeUnknown {
			return arg1
		}
		return firstArg
	case tc.spanEqLit(s, e, "normalize"), tc.spanEqLit(s, e, "mix"), tc.spanEqLit(s, e, "clamp"),
		tc.spanEqLit(s, e, "smoothstep"), tc.spanEqLit(s, e, "step"), tc.spanEqLit(s, e, "reflect"),
		tc.spanEqLit(s, e, "refract"), tc.spanEqLit(s, e, "fma"), tc.spanEqLit(s, e, "pow"),
		tc.spanEqLit(s, e, "exp"), tc.spanEqLit(s, e, "log"), tc.spanEqLit(s, e, "sqrt"),
		tc.spanEqLit(s, e, "inverseSqrt"), tc.spanEqLit(s, e, "abs"), tc.spanEqLit(s, e, "min"),
		tc.spanEqLit(s, e, "max"), tc.spanEqLit(s, e, "sin"), tc.spanEqLit(s, e, "cos"),
		tc.spanEqLit(s, e, "tan"), tc.spanEqLit(s, e, "atan2"), tc.spanEqLit(s, e, "floor"),
		tc.spanEqLit(s, e, "ceil"), tc.spanEqLit(s, e, "fract"), tc.spanEqLit(s, e, "round"),
		tc.spanEqLit(s, e, "saturate"), tc.spanEqLit(s, e, "dpdx"), tc.spanEqLit(s, e, "dpdy"),
		tc.spanEqLit(s, e, "countOneBits"), tc.spanEqLit(s, e, "reverseBits"):
		return firstArg
	default:
		return firstArg
	}
}
