package main

import "hash/crc32"

var (
	gSess      SmtpSession
	gStreamBuf [4096]byte
	gLineBuf   [256]byte
)

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func feedStreamStr(s string) int {
	n := copy(gStreamBuf[:], s)
	return gSess.FeedPipelinedBatch(gStreamBuf[:n])
}

func feedLineStr(s string) uint16 {
	n := copy(gLineBuf[:], s)
	return gSess.FeedLine(gLineBuf[:n])
}

func eqBytesStr(b []byte, s string) bool {
	if len(b) != len(s) {
		return false
	}
	for i := 0; i < len(b); i++ {
		if b[i] != s[i] {
			return false
		}
	}
	return true
}

func runKnownAnswerTests() bool {
	tbl := ensureCrcTable()

	// 1. Pipelined ESMTP session with dot-stuffed message body
	gSess.Reset(1024 * 1024)
	if gSess.Connect() != 220 {
		return false
	}
	batch1 := "EHLO mail.example.org\r\n" +
		"MAIL FROM:<sender@example.org> SIZE=256 BODY=8BITMIME\r\n" +
		"RCPT TO:<alice@glorp.test>\r\n" +
		"RCPT TO:<bob@glorp.test>\r\n" +
		"DATA\r\n" +
		"From: sender@example.org\r\n" +
		"To: alice@glorp.test\r\n" +
		"Subject: Folded\r\n" +
		" Subject Line\r\n" +
		"Content-Transfer-Encoding: base64\r\n" +
		"\r\n" +
		"SGVsbG8sIFNNVFAh\r\n" +
		".\r\n" +
		"QUIT\r\n"

	feedStreamStr(batch1)
	if gSess.ReplyCount != 8 {
		return false
	}
	wantCodes := [8]uint16{220, 250, 250, 250, 250, 354, 250, 221}
	for i := 0; i < 8; i++ {
		if gSess.ReplyCodes[i] != wantCodes[i] {
			return false
		}
	}
	if !gSess.HasEnvelope || !gSess.LastEnvelope.HasSubject || gSess.TxCount != 1 {
		return false
	}
	if gSess.LastEnvelope.DecodedBytes != 12 { // "Hello, SMTP!"
		return false
	}

	// 2. Verify dot-unstuffing turns "..DotLine" into ".DotLine"
	gSess.Reset(65536)
	gSess.Connect()
	feedStreamStr(
		"EHLO client.local\r\n" +
			"MAIL FROM:<a@b.c>\r\n" +
			"RCPT TO:<d@e.f>\r\n" +
			"DATA\r\n" +
			"From: a@b.c\r\n" +
			"\r\n" +
			"..DotLine\r\n" +
			"...\r\n" +
			".\r\n",
	)
	expectedBody := ".DotLine\r\n..\r\n"
	nExp := copy(gLineBuf[:], expectedBody)
	if !gSess.HasEnvelope || gSess.LastEnvelope.BodyCRC32 != crc32.Update(0, tbl, gLineBuf[:nExp]) {
		return false
	}

	// 3. Invalid FSM transitions + AUTH PLAIN
	gSess.Reset(65536)
	gSess.Connect()
	if feedLineStr("EHLO auth.local\r\n") != 250 {
		return false
	}
	if feedLineStr("RCPT TO:<x@y.z>\r\n") != 503 {
		return false
	}
	if feedLineStr("AUTH PLAIN AGFsaWNlAHMzY3IzdA==\r\n") != 235 {
		return false
	}
	if !gSess.Authenticated || !eqBytesStr(gSess.AuthUser[:gSess.AuthUserLen], "alice") {
		return false
	}

	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !runKnownAnswerTests() {
		return 0xDEAD0001
	}

	sessions := [4]string{
		// Session 0: Pipelined multi-recipient ESMTP + multipart MIME with base64 attachment
		"EHLO relay1.glorp.net\r\n" +
			"AUTH PLAIN AGFsaWNlAHMzY3IzdA==\r\n" +
			"MAIL FROM:<bounce+1024@glorp.net> SIZE=1024 BODY=8BITMIME SMTPUTF8\r\n" +
			"RCPT TO:<ops@target.org>\r\n" +
			"RCPT TO:<audit@target.org>\r\n" +
			"RCPT TO:<archive@target.org>\r\n" +
			"DATA\r\n" +
			"From: Ops <ops@glorp.net>\r\n" +
			"To: Team <ops@target.org>\r\n" +
			"Subject: Nightly Report\r\n" +
			" (Shard 04)\r\n" +
			"Message-ID: <20261218.01@glorp.net>\r\n" +
			"MIME-Version: 1.0\r\n" +
			"Content-Type: multipart/mixed; boundary=\"bnd_glorp_42\"\r\n" +
			"\r\n" +
			"--bnd_glorp_42\r\n" +
			"Content-Type: text/plain\r\n" +
			"\r\n" +
			"..Status: OK\r\n" +
			"--bnd_glorp_42\r\n" +
			"Content-Type: application/octet-stream\r\n" +
			"Content-Transfer-Encoding: base64\r\n" +
			"\r\n" +
			"R0xPUlAtV0FTTS1TTVRQLVBBWUxPQUQtMDE=\r\n" +
			"--bnd_glorp_42--\r\n" +
			".\r\n" +
			"NOOP\r\n" +
			"QUIT\r\n",

		// Session 1: AUTH LOGIN + RSET + second transaction + dot-stuffing stress
		"EHLO app-node-02\r\n" +
			"AUTH LOGIN\r\n" +
			"YWRtaW4=\r\n" +
			"cGFzc3dvcmQ=\r\n" +
			"MAIL FROM:<noreply@app.io> SIZE=512\r\n" +
			"RCPT TO:<user1@app.io>\r\n" +
			"RSET\r\n" +
			"MAIL FROM:<>\r\n" +
			"RCPT TO:<postmaster>\r\n" +
			"DATA\r\n" +
			"From: Mailer-Daemon <postmaster@app.io>\r\n" +
			"Subject: DSN\r\n" +
			"\r\n" +
			"..Line1\r\n" +
			"...Line2\r\n" +
			"PlainLine3\r\n" +
			".\r\n" +
			"QUIT\r\n",

		// Session 2: Legacy HELO rejecting ESMTP params + error recovery + valid base64 body
		"HELO legacy.mx\r\n" +
			"MAIL FROM:<old@legacy.mx> SIZE=100\r\n" +
			"MAIL FROM:<old@legacy.mx>\r\n" +
			"DATA\r\n" +
			"RCPT TO:<dest@legacy.mx>\r\n" +
			"VRFY dest\r\n" +
			"DATA\r\n" +
			"From: old@legacy.mx\r\n" +
			"To: dest@legacy.mx\r\n" +
			"Content-Transfer-Encoding: base64\r\n" +
			"\r\n" +
			"VGhpcyBpcyBhIHZhbGlkIFJGQyA1MzIxIGVudmVsb3BlIQ==\r\n" +
			".\r\n" +
			"QUIT\r\n",

		// Session 3: Oversize rejection + unknown command + pipelined clean send
		"EHLO bulk.sender\r\n" +
			"MAIL FROM:<bulk@sender.test> SIZE=99999999\r\n" +
			"FROBNICATE\r\n" +
			"MAIL FROM:<bulk@sender.test> SIZE=200\r\n" +
			"RCPT TO:<recv@sender.test>\r\n" +
			"DATA\r\n" +
			"From: bulk@sender.test\r\n" +
			"To: recv@sender.test\r\n" +
			"Subject: Batch\r\n" +
			" Line 1\r\n" +
			" Line 2\r\n" +
			"\r\n" +
			"Payload body line\r\n" +
			".\r\n" +
			"QUIT\r\n",
	}

	var h uint64 = 14695981039346656037
	for round := 0; round < 16; round++ {
		for idx := 0; idx < len(sessions); idx++ {
			gSess.Reset(65536)
			gSess.Connect()
			lines := feedStreamStr(sessions[idx])
			h = mix64(h, uint64(lines))
			h = mix64(h, uint64(gSess.State))
			h = mix64(h, uint64(gSess.TxCount))
			for r := 0; r < gSess.ReplyCount; r++ {
				h = mix64(h, uint64(gSess.ReplyCodes[r]))
			}
			if gSess.HasEnvelope {
				env := &gSess.LastEnvelope
				h = mix64(h, uint64(env.HeaderCount))
				h = mix64(h, uint64(env.PartCount))
				h = mix64(h, uint64(env.BodyBytes))
				h = mix64(h, uint64(env.BodyCRC32))
				h = mix64(h, uint64(env.DecodedBytes))
				h = mix64(h, uint64(env.DecodedCRC32))
				h = mix64(h, env.HeadersHash)
			}
		}
	}

	return h
}
