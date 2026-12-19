package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/sha256"
)

// HKDF-SHA256 (RFC 5869) Extract + Expand
func hkdfSHA256(ikm, salt, info []byte, out []byte) {
	if len(salt) == 0 {
		salt = make([]byte, sha256.Size)
	}
	mac := hmac.New(sha256.New, salt)
	mac.Write(ikm)
	prk := mac.Sum(nil)

	var t []byte
	pos := 0
	counter := byte(1)
	for pos < len(out) {
		m := hmac.New(sha256.New, prk)
		m.Write(t)
		m.Write(info)
		m.Write([]byte{counter})
		t = m.Sum(t[:0])
		n := copy(out[pos:], t)
		pos += n
		counter++
	}
}

type EciesEnvelope struct {
	EphemeralPub [32]byte
	Nonce        [12]byte
	Ciphertext   []byte
}

func eciesSeal(recipientPub *ecdh.PublicKey, ephPriv *ecdh.PrivateKey, salt, info, aad, plaintext []byte, dst []byte) (EciesEnvelope, bool) {
	var env EciesEnvelope
	shared, err := ephPriv.ECDH(recipientPub)
	if err != nil {
		return env, false
	}

	// Derive 16-byte AES-128 key + 12-byte GCM nonce via HKDF-SHA256
	// Include ephemeral public key in HKDF info context to bind key to envelope
	ephPubBytes := ephPriv.PublicKey().Bytes()
	copy(env.EphemeralPub[:], ephPubBytes)

	ctxInfo := make([]byte, 0, len(info)+64)
	ctxInfo = append(ctxInfo, info...)
	ctxInfo = append(ctxInfo, ephPubBytes...)
	ctxInfo = append(ctxInfo, recipientPub.Bytes()...)

	var okm [28]byte
	hkdfSHA256(shared, salt, ctxInfo, okm[:])
	copy(env.Nonce[:], okm[16:28])

	block, err := aes.NewCipher(okm[:16])
	if err != nil {
		return env, false
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return env, false
	}

	env.Ciphertext = gcm.Seal(dst[:0], env.Nonce[:], plaintext, aad)
	return env, true
}

func eciesOpen(recipientPriv *ecdh.PrivateKey, env *EciesEnvelope, salt, info, aad []byte, dst []byte) ([]byte, bool) {
	ephPub, err := ecdh.X25519().NewPublicKey(env.EphemeralPub[:])
	if err != nil {
		return nil, false
	}
	shared, err := recipientPriv.ECDH(ephPub)
	if err != nil {
		return nil, false
	}

	ctxInfo := make([]byte, 0, len(info)+64)
	ctxInfo = append(ctxInfo, info...)
	ctxInfo = append(ctxInfo, env.EphemeralPub[:]...)
	ctxInfo = append(ctxInfo, recipientPriv.PublicKey().Bytes()...)

	var okm [28]byte
	hkdfSHA256(shared, salt, ctxInfo, okm[:])

	block, err := aes.NewCipher(okm[:16])
	if err != nil {
		return nil, false
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, false
	}

	pt, err := gcm.Open(dst[:0], env.Nonce[:], env.Ciphertext, aad)
	if err != nil {
		return nil, false
	}
	return pt, true
}

var (
	gSealBuf [512]byte
	gOpenBuf [512]byte
	gMsgBuf  [256]byte
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv64Bytes(h uint64, b []byte) uint64 {
	for _, v := range b {
		h ^= uint64(v)
		h *= 1099511628211
	}
	return h
}

//go:noinline
func quantizeScore(x float64) uint32 {
	// Ensures nontrapping saturating float-to-int instruction in Wasm 2.0
	if x < 0 {
		return 0
	}
	return uint32(x)
}

//go:export benchmark
func benchmark() uint64 {
	rng := uint64(0x25519ec1e5a11)
	h := uint64(14695981039346656037)
	curve := ecdh.X25519()

	salt := []byte("glorp-ecies-hkdf-salt-v2")
	info := []byte("ecies-x25519-hkdf-sha256-aes128gcm")
	aad := []byte("header:envelope-v1")

	var recipSeed [32]byte
	var ephSeed [32]byte

	for round := 0; round < 4; round++ {
		for i := 0; i < 32; i++ {
			recipSeed[i] = byte(splitmix64(&rng) >> 8)
			ephSeed[i] = byte(splitmix64(&rng) >> 16)
		}
		recipPriv, err := curve.NewPrivateKey(recipSeed[:])
		if err != nil {
			continue
		}
		ephPriv, err := curve.NewPrivateKey(ephSeed[:])
		if err != nil {
			continue
		}

		msgLen := 64 + round*48
		for i := 0; i < msgLen; i++ {
			gMsgBuf[i] = byte(splitmix64(&rng) >> 24)
		}

		env, ok := eciesSeal(recipPriv.PublicKey(), ephPriv, salt, info, aad, gMsgBuf[:msgLen], gSealBuf[:0])
		if ok {
			h = fnv64Bytes(h, env.EphemeralPub[:])
			h = fnv64Bytes(h, env.Nonce[:])
			h = fnv64Bytes(h, env.Ciphertext)
		}

		pt, okOpen := eciesOpen(recipPriv, &env, salt, info, aad, gOpenBuf[:0])
		match := uint64(0)
		if okOpen && len(pt) == msgLen {
			match = 1
			for i := 0; i < msgLen; i++ {
				if pt[i] != gMsgBuf[i] {
					match = 0
					break
				}
			}
		}
		h ^= match
		h *= 1099511628211

		// Verify tampered ciphertext fails AEAD authentication
		env.Ciphertext[0] ^= 0x5a
		_, badOpen := eciesOpen(recipPriv, &env, salt, info, aad, gOpenBuf[:0])
		if !badOpen {
			h ^= uint64(quantizeScore(float64(len(env.Ciphertext)) * 1.5))
			h *= 1099511628211
		}
	}

	return h
}

func main() {}
