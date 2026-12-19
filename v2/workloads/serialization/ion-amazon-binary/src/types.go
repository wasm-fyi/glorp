package main

import (
	"math"
	"math/big"
)

type IonType uint8

const (
	IonNull IonType = iota
	IonBool
	IonInt
	IonFloat
	IonDecimal
	IonTimestamp
	IonSymbol
	IonString
	IonClob
	IonBlob
	IonList
	IonSExp
	IonStruct
)

type IonDecimalVal struct {
	Neg   bool
	Exp   int32
	Coeff []byte // signed magnitude big-endian bytes (without sign bit)
}

type IonTimestampVal struct {
	OffsetMin int32 // VarInt offset in minutes from UTC
	Year      uint16
	Month     uint8
	Day       uint8
	Hour      uint8
	Minute    uint8
	Second    uint8
	FracExp   int32
	FracCoeff int64
}

type IonField struct {
	Key   string
	KeyID uint32
	Val   IonVal
}

type IonVal struct {
	Type        IonType
	NullType    uint8
	Annotations []string
	B           bool
	I64         int64
	NegBig      bool
	U64         uint64
	F64         float64
	Dec         IonDecimalVal
	TS          IonTimestampVal
	Sym         string
	SymID       uint32
	Str         string
	Bytes       []byte
	Items       []IonVal
	Fields      []IonField
}

// High-precision decimal scale helper using Go stdlib math/big.
func decimalScaledSumCheck(decimals []IonDecimalVal) uint64 {
	var acc, term, ten, pow big.Int
	ten.SetInt64(10)
	for i := 0; i < len(decimals); i++ {
		d := decimals[i]
		term.SetBytes(d.Coeff)
		if d.Neg {
			term.Neg(&term)
		}
		// Normalize to scale 10^-12 for exact cross-exponent integer sum
		shift := int64(d.Exp) + 12
		if shift > 0 && shift <= 24 {
			var expBig big.Int
			expBig.SetInt64(shift)
			pow.Exp(&ten, &expBig, nil)
			term.Mul(&term, &pow)
		} else if shift < 0 && shift >= -24 {
			var expBig big.Int
			expBig.SetInt64(-shift)
			pow.Exp(&ten, &expBig, nil)
			term.Quo(&term, &pow)
		}
		acc.Add(&acc, &term)
	}
	absBytes := acc.Bytes()
	h := uint64(14695981039346656037)
	if acc.Sign() < 0 {
		h ^= 0xFF
		h *= 1099511628211
	}
	for i := 0; i < len(absBytes); i++ {
		h ^= uint64(absBytes[i])
		h *= 1099511628211
	}
	return h
}

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func fnv1aBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func hashIonVal(h uint64, v IonVal) uint64 {
	h = fnv1a64(h, uint64(v.Type))
	for i := 0; i < len(v.Annotations); i++ {
		h = fnv1aBytes(h, []byte(v.Annotations[i]))
	}
	switch v.Type {
	case IonNull:
		h = fnv1a64(h, uint64(v.NullType))
	case IonBool:
		if v.B {
			h = fnv1a64(h, 1)
		} else {
			h = fnv1a64(h, 0)
		}
	case IonInt:
		if v.NegBig {
			h = fnv1a64(h, 1)
		}
		h = fnv1a64(h, v.U64)
	case IonFloat:
		h = fnv1a64(h, math.Float64bits(v.F64))
	case IonDecimal:
		if v.Dec.Neg {
			h = fnv1a64(h, 1)
		}
		h = fnv1a64(h, uint64(int64(v.Dec.Exp)))
		h = fnv1aBytes(h, v.Dec.Coeff)
	case IonTimestamp:
		h = fnv1a64(h, uint64(int64(v.TS.OffsetMin)))
		h = fnv1a64(h, uint64(v.TS.Year)<<32|uint64(v.TS.Month)<<24|uint64(v.TS.Day)<<16|uint64(v.TS.Hour)<<8|uint64(v.TS.Minute))
		h = fnv1a64(h, uint64(v.TS.Second)^uint64(int64(v.TS.FracExp))<<16^uint64(v.TS.FracCoeff))
	case IonSymbol:
		h = fnv1aBytes(h, []byte(v.Sym))
	case IonString:
		h = fnv1aBytes(h, []byte(v.Str))
	case IonClob, IonBlob:
		h = fnv1aBytes(h, v.Bytes)
	case IonList, IonSExp:
		for i := 0; i < len(v.Items); i++ {
			h = hashIonVal(h, v.Items[i])
		}
	case IonStruct:
		for i := 0; i < len(v.Fields); i++ {
			h = fnv1aBytes(h, []byte(v.Fields[i].Key))
			h = hashIonVal(h, v.Fields[i].Val)
		}
	}
	return h
}
