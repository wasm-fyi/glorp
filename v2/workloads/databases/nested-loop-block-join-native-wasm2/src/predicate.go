package main

type PredKind uint8

const (
	PredIntervalOverlap PredKind = iota
	PredBandJoin
	PredInequalityComposite
)

type ThetaPred struct {
	Kind      PredKind
	BandWidth int32
	Threshold int32
	Mask      uint16
}

func (p *ThetaPred) Eval(r, s *Tuple) bool {
	switch p.Kind {
	case PredIntervalOverlap:
		return r.Dept == s.Dept && r.Low <= s.High && s.Low <= r.High
	case PredBandJoin:
		diff := r.Key - s.Key
		if diff < 0 {
			diff = -diff
		}
		return diff <= p.BandWidth && r.Val > s.Val && ((r.Tag ^ s.Tag) & p.Mask) == 0
	case PredInequalityComposite:
		return r.Key < s.Key && (r.Val+s.Val) >= p.Threshold && (r.Tag&p.Mask) != (s.Tag&p.Mask)
	default:
		return false
	}
}
