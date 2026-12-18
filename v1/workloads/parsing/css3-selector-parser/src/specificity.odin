package css3

simple_specificity :: proc(a: ^CssArena, s: ^SimpleSelector) -> Specificity {
	#partial switch s.kind {
	case .Id:
		return Specificity{a = 1, b = 0, c = 0}
	case .Class, .Attr, .PseudoFirstChild, .PseudoLastChild, .PseudoOnlyChild,
	     .PseudoEmpty, .PseudoRoot, .PseudoOtherClass:
		return Specificity{a = 0, b = 1, c = 0}
	case .PseudoNthChild, .PseudoNthLastChild:
		base := Specificity{a = 0, b = 1, c = 0}
		if s.sub_list_idx >= 0 {
			return spec_add(base, list_max_specificity(a, s.sub_list_idx))
		}
		return base
	case .Type, .PseudoElement:
		return Specificity{a = 0, b = 0, c = 1}
	case .Universal:
		return Specificity{a = 0, b = 0, c = 0}
	case .PseudoWhere:
		return Specificity{a = 0, b = 0, c = 0}
	case .PseudoIs, .PseudoNot, .PseudoHas:
		if s.sub_list_idx >= 0 {
			return list_max_specificity(a, s.sub_list_idx)
		}
		return Specificity{a = 0, b = 0, c = 0}
	}
	return Specificity{}
}

compound_specificity :: proc(a: ^CssArena, c: ^CompoundSelector) -> Specificity {
	total := Specificity{}
	for i := 0; i < int(c.simple_count); i += 1 {
		s := &a.simples[c.simple_indices[i]]
		total = spec_add(total, simple_specificity(a, s))
	}
	return total
}

complex_specificity :: proc(a: ^CssArena, cx: ^ComplexSelector) -> Specificity {
	total := Specificity{}
	for i := 0; i < int(cx.comp_count); i += 1 {
		c := &a.compounds[cx.comp_indices[i]]
		total = spec_add(total, compound_specificity(a, c))
	}
	return total
}

list_max_specificity :: proc(a: ^CssArena, list_idx: i32) -> Specificity {
	if list_idx < 0 || int(list_idx) >= a.list_cnt {
		return Specificity{}
	}
	l := &a.lists[list_idx]
	best := Specificity{}
	for i := 0; i < int(l.complex_count); i += 1 {
		cx := &a.complexes[l.complex_indices[i]]
		sp := complex_specificity(a, cx)
		best = spec_max(best, sp)
	}
	return best
}
