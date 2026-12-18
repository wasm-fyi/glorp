package main

import "unsafe"

var gSynthBuf [32768]byte
var gSynthLen int

func bytesToStringNoAlloc(b []byte) string {
	if len(b) == 0 {
		return ""
	}
	return unsafe.String(&b[0], len(b))
}

func synthPutStr(s string) {
	for i := 0; i < len(s); i++ {
		if gSynthLen < len(gSynthBuf) {
			gSynthBuf[gSynthLen] = s[i]
			gSynthLen++
		}
	}
}

func synthPutByte(c byte) {
	if gSynthLen < len(gSynthBuf) {
		gSynthBuf[gSynthLen] = c
		gSynthLen++
	}
}

func synthPutUint(v uint64) {
	var tmp [24]byte
	n := 0
	if v == 0 {
		synthPutByte('0')
		return
	}
	for v > 0 {
		tmp[n] = byte('0' + v%10)
		v /= 10
		n++
	}
	for i := n - 1; i >= 0; i-- {
		synthPutByte(tmp[i])
	}
}

func buildSynthPayload() string {
	gSynthLen = 0
	synthPutStr(`{"meta":{"version":1,"tags":["wasm","json","rfc8259"],"emoji":"\uD83D\uDE80\uD83C\uDF0D"},"records":[`)

	var rng uint64 = 0x9E3779B97F4A7C15
	for i := 0; i < 160; i++ {
		if i > 0 {
			synthPutByte(',')
		}
		rng += 0x9E3779B97F4A7C15
		z := rng
		z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
		z = (z ^ (z >> 27)) * 0x94D049BB133111EB
		r := z ^ (z >> 31)

		synthPutStr(`{"id":`)
		synthPutUint(uint64(i))
		synthPutStr(`,"score":-`)
		synthPutUint((r % 900) + 1)
		synthPutByte('.')
		synthPutUint((r >> 12) % 100)
		synthPutStr(`e+1,"active":`)
		if (r & 1) == 0 {
			synthPutStr("true")
		} else {
			synthPutStr("false")
		}
		synthPutStr(`,"note":"row\t`)
		synthPutUint((r >> 20) % 9999)
		synthPutStr(`\u00E9\uD83D\uDCBB","flags":[`)
		synthPutUint(r & 7)
		synthPutByte(',')
		if (r & 8) == 0 {
			synthPutStr("null")
		} else {
			synthPutUint((r >> 4) & 31)
		}
		synthPutStr(`]}`)
	}
	synthPutStr(`]}`)
	return bytesToStringNoAlloc(gSynthBuf[:gSynthLen])
}

func getValidDoc(i int) string {
	switch i {
	case 0:
		return `{"hello":"world","nums":[0,-0,42,-9007199254740991,3.141592653589793,1e-5,2.5E+3],"flags":[true,false,null]}`
	case 1:
		return `{"surrogates":"\uD83D\uDE80\uD834\uDD1E","escapes":"\"\\\/\b\f\n\r\t\u0041","a/b":123,"c~d":[10,20,30]}`
	case 2:
		return `[[[[[[[[[[[[[[[1,2,3]]]]]]]]]]]]]]]`
	default:
		return `{"empty_obj":{},"empty_arr":[],"utf8":"café 日本語 🚀"}`
	}
}

const numValidDocs = 4

func getInvalidDoc(i int) string {
	switch i {
	case 0:
		return `+1`
	case 1:
		return `01`
	case 2:
		return `-01`
	case 3:
		return `.5`
	case 4:
		return `1.`
	case 5:
		return `1e`
	case 6:
		return `"\uD800"`
	case 7:
		return `"\uD83D\u0041"`
	case 8:
		return `"\uDC00"`
	case 9:
		return "\"bad\nnewline\""
	case 10:
		return `"\q"`
	case 11:
		return `[1,2,]`
	case 12:
		return `{"a":1,}`
	case 13:
		return `{"a" 1}`
	case 14:
		return `{} trailing`
	default:
		return "\"\xff\xfe\""
	}
}

const numInvalidDocs = 16
