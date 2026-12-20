package main

// OpenRISC 1000 Special Purpose Registers (SPRs)
SPR_VR    :: 0x0000
SPR_UPR   :: 0x0001
SPR_SR    :: 0x0011
SPR_EPCR0 :: 0x0020
SPR_EEAR0 :: 0x0030
SPR_ESR0  :: 0x0040

SPR_MACLO :: 0x2801
SPR_MACHI :: 0x2802

SPR_PICMR :: 0x4800
SPR_PICSR :: 0x4802

SPR_TTMR  :: 0x5000
SPR_TTCR  :: 0x5001

// SR bit masks
SR_SM  :: u32(1 << 0)
SR_TEE :: u32(1 << 1)
SR_IEE :: u32(1 << 2)
SR_F   :: u32(1 << 9)
SR_CY  :: u32(1 << 10)
SR_OV  :: u32(1 << 11)
SR_OVE :: u32(1 << 12)
SR_FO  :: u32(1 << 15)

// TTMR bit masks
TTMR_M_MASK  :: u32(3 << 30)
TTMR_IE      :: u32(1 << 29)
TTMR_IP      :: u32(1 << 28)
TTMR_TP_MASK :: u32(0x0FFFFFFF)

// Exception vectors
VEC_TICK_TIMER :: u32(0x0500)
VEC_ALIGNMENT  :: u32(0x0600)
VEC_ILLEGAL    :: u32(0x0700)
VEC_EXT_INT    :: u32(0x0800)
VEC_SYSCALL    :: u32(0x0C00)
VEC_TRAP       :: u32(0x0E00)

SprFile :: struct {
	vr:    u32,
	upr:   u32,
	sr:    u32,
	epcr0: u32,
	eear0: u32,
	esr0:  u32,
	maclo: u32,
	machi: u32,
	picmr: u32,
	picsr: u32,
	ttmr:  u32,
	ttcr:  u32,
}

spr_reset :: proc "contextless" (s: ^SprFile) {
	s.vr = 0x12000001
	s.upr = 0x000003C1 // UP | MAC | PIC | TT
	s.sr = SR_FO | SR_SM
	s.epcr0 = 0
	s.eear0 = 0
	s.esr0 = 0
	s.maclo = 0
	s.machi = 0
	s.picmr = 0
	s.picsr = 0
	s.ttmr = 0
	s.ttcr = 0
}

spr_read :: proc "contextless" (s: ^SprFile, idx: u32) -> u32 {
	switch idx {
	case SPR_VR:    return s.vr
	case SPR_UPR:   return s.upr
	case SPR_SR:    return s.sr
	case SPR_EPCR0: return s.epcr0
	case SPR_EEAR0: return s.eear0
	case SPR_ESR0:  return s.esr0
	case SPR_MACLO: return s.maclo
	case SPR_MACHI: return s.machi
	case SPR_PICMR: return s.picmr
	case SPR_PICSR: return s.picsr
	case SPR_TTMR:  return s.ttmr
	case SPR_TTCR:  return s.ttcr
	}
	return 0
}

spr_write :: proc "contextless" (s: ^SprFile, idx: u32, val: u32) {
	switch idx {
	case SPR_SR:    s.sr = (val & ~u32(SR_FO)) | SR_FO
	case SPR_EPCR0: s.epcr0 = val
	case SPR_EEAR0: s.eear0 = val
	case SPR_ESR0:  s.esr0 = val
	case SPR_MACLO: s.maclo = val
	case SPR_MACHI: s.machi = val
	case SPR_PICMR: s.picmr = val
	case SPR_PICSR: s.picsr &= ~val // write-1-to-clear
	case SPR_TTMR:  s.ttmr = val
	case SPR_TTCR:  s.ttcr = val & TTMR_TP_MASK
	}
}

tick_timer_step :: proc "contextless" (s: ^SprFile) {
	mode := (s.ttmr >> 30) & 3
	if mode == 0 {
		return
	}
	tp := s.ttmr & TTMR_TP_MASK
	s.ttcr = (s.ttcr + 1) & TTMR_TP_MASK
	if s.ttcr == tp {
		if (s.ttmr & TTMR_IE) != 0 {
			s.ttmr |= TTMR_IP
		}
		if mode == 1 {
			// Auto-restart mode
			s.ttcr = 0
		} else if mode == 2 {
			// Single-run stop mode
			s.ttmr &= ~TTMR_M_MASK
		}
	}
}
