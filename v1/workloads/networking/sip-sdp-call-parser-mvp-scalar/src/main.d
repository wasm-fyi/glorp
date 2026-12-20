module main;

import simd_scan;
import sdp;
import sip_parser;
import dialog_table;

@nogc nothrow:

__gshared DialogTable g_dialogs;
__gshared ubyte[4096] g_msg_buf;
__gshared ubyte[2048] g_sdp_buf;

private uint appendBytes(ubyte* dst, uint pos, const(char)* s, uint len) {
    foreach (i; 0 .. len) dst[pos + i] = cast(ubyte)s[i];
    return pos + len;
}

private uint appendLit(string lit)(ubyte* dst, uint pos) {
    return appendBytes(dst, pos, lit.ptr, cast(uint)lit.length);
}

private uint appendUint(ubyte* dst, uint pos, uint v) {
    ubyte[12] tmp = void;
    uint n = 0;
    if (v == 0) {
        dst[pos] = '0';
        return pos + 1;
    }
    while (v > 0) {
        tmp[n++] = cast(ubyte)('0' + (v % 10));
        v /= 10;
    }
    foreach (i; 0 .. n) {
        dst[pos + i] = tmp[n - 1 - i];
    }
    return pos + n;
}

private uint buildOfferSdp(uint callIdx, bool reInvite) {
    uint p = 0;
    p = appendLit!"v=0\r\no=alice "(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, 2890844526u + callIdx);
    p = appendLit!" "(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, reInvite ? 2 : 1);
    p = appendLit!" IN IP4 10.42.0.10\r\ns=GlorpVoIP\r\nc=IN IP4 10.42.0.10\r\nt=0 0\r\n"(g_sdp_buf.ptr, p);

    p = appendLit!"m=audio 49170 RTP/SAVPF 111 9 0 8 101\r\n"(g_sdp_buf.ptr, p);
    p = appendLit!"a=mid:0\r\na=sendrecv\r\n"(g_sdp_buf.ptr, p);
    p = appendLit!"a=ice-ufrag:ufrA"(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, callIdx);
    p = appendLit!"\r\na=ice-pwd:pwdSecretOffer000"(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, callIdx);
    p = appendLit!"\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;useinbandfec=1\r\n"(g_sdp_buf.ptr, p);
    p = appendLit!"a=rtpmap:101 telephone-event/8000\r\na=candidate:1 1 UDP 2122260223 10.42.0.10 49170 typ host\r\n"(g_sdp_buf.ptr, p);

    if ((callIdx & 1) == 0 || reInvite) {
        p = appendLit!"m=video 51372 RTP/SAVPF 96 98\r\n"(g_sdp_buf.ptr, p);
        p = appendLit!"a=mid:1\r\na=sendrecv\r\n"(g_sdp_buf.ptr, p);
        p = appendLit!"a=ice-ufrag:vidA"(g_sdp_buf.ptr, p);
        p = appendUint(g_sdp_buf.ptr, p, callIdx);
        p = appendLit!"\r\na=rtpmap:96 VP9/90000\r\na=rtpmap:98 H264/90000\r\na=fmtp:98 profile-level-id=42e01f\r\n"(g_sdp_buf.ptr, p);
    }
    return p;
}

private uint buildAnswerSdp(uint callIdx, bool early) {
    uint p = 0;
    p = appendLit!"v=0\r\no=bob "(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, 88123000u + callIdx);
    p = appendLit!" 1 IN IP4 198.51.100.20\r\ns=-\r\nc=IN IP4 198.51.100.20\r\nt=0 0\r\n"(g_sdp_buf.ptr, p);

    p = appendLit!"m=audio 34560 RTP/SAVPF 109 8 0\r\n"(g_sdp_buf.ptr, p);
    p = appendLit!"a=mid:0\r\n"(g_sdp_buf.ptr, p);
    if (early) p = appendLit!"a=recvonly\r\n"(g_sdp_buf.ptr, p);
    else p = appendLit!"a=sendrecv\r\n"(g_sdp_buf.ptr, p);
    p = appendLit!"a=ice-ufrag:ufrB"(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, callIdx);
    p = appendLit!"\r\na=ice-pwd:pwdSecretAnswer00"(g_sdp_buf.ptr, p);
    p = appendUint(g_sdp_buf.ptr, p, callIdx);
    p = appendLit!"\r\na=rtpmap:109 OPUS/48000/2\r\na=candidate:1 1 UDP 2122260223 198.51.100.20 34560 typ host\r\n"(g_sdp_buf.ptr, p);

    if ((callIdx & 1) == 0) {
        p = appendLit!"m=video 38800 RTP/SAVPF 102\r\n"(g_sdp_buf.ptr, p);
        p = appendLit!"a=mid:1\r\na=sendrecv\r\n"(g_sdp_buf.ptr, p);
        p = appendLit!"a=ice-ufrag:vidB"(g_sdp_buf.ptr, p);
        p = appendUint(g_sdp_buf.ptr, p, callIdx);
        p = appendLit!"\r\na=rtpmap:102 H264/90000\r\n"(g_sdp_buf.ptr, p);
    }
    return p;
}

private uint buildSipRequest(
    string method,
    uint callIdx,
    uint cseq,
    string cseqMethod,
    bool compact,
    uint sdpLen
) {
    uint p = 0;
    p = appendBytes(g_msg_buf.ptr, p, method.ptr, cast(uint)method.length);
    p = appendLit!" sip:bob@sip.glorp.net SIP/2.0\r\n"(g_msg_buf.ptr, p);

    if (compact) p = appendLit!"v: SIP/2.0/UDP 10.42.0.10:5060;branch=z9hG4bK-"(g_msg_buf.ptr, p);
    else p = appendLit!"Via: SIP/2.0/UDP 10.42.0.10:5060;\r\n branch=z9hG4bK-"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx * 100 + cseq);
    p = appendLit!";rport\r\n"(g_msg_buf.ptr, p);

    p = appendLit!"Max-Forwards: 70\r\n"(g_msg_buf.ptr, p);
    if (compact) p = appendLit!"f: <sip:alice@atlanta.glorp.net>;tag=ftag"(g_msg_buf.ptr, p);
    else p = appendLit!"From: \"Alice\" <sip:alice@atlanta.glorp.net>;tag=ftag"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"\r\n"(g_msg_buf.ptr, p);

    if (compact) p = appendLit!"t: <sip:bob@sip.glorp.net>;tag=ttag"(g_msg_buf.ptr, p);
    else p = appendLit!"To: <sip:bob@sip.glorp.net>;tag=ttag"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"\r\n"(g_msg_buf.ptr, p);

    if (compact) p = appendLit!"i: call-"(g_msg_buf.ptr, p);
    else p = appendLit!"Call-ID: call-"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"@10.42.0.10\r\n"(g_msg_buf.ptr, p);

    p = appendLit!"CSeq: "(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, cseq);
    p = appendLit!" "(g_msg_buf.ptr, p);
    p = appendBytes(g_msg_buf.ptr, p, cseqMethod.ptr, cast(uint)cseqMethod.length);
    p = appendLit!"\r\n"(g_msg_buf.ptr, p);

    if (sdpLen > 0) {
        p = appendLit!"Content-Type: application/sdp\r\nContent-Length: "(g_msg_buf.ptr, p);
        p = appendUint(g_msg_buf.ptr, p, sdpLen);
        p = appendLit!"\r\n\r\n"(g_msg_buf.ptr, p);
        foreach (k; 0 .. sdpLen) g_msg_buf[p + k] = g_sdp_buf[k];
        p += sdpLen;
    } else {
        p = appendLit!"Content-Length: 0\r\n\r\n"(g_msg_buf.ptr, p);
    }
    return p;
}

private uint buildSipResponse(
    uint code,
    string reason,
    uint callIdx,
    uint cseq,
    string cseqMethod,
    uint sdpLen
) {
    uint p = 0;
    p = appendLit!"SIP/2.0 "(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, code);
    p = appendLit!" "(g_msg_buf.ptr, p);
    p = appendBytes(g_msg_buf.ptr, p, reason.ptr, cast(uint)reason.length);
    p = appendLit!"\r\nVia: SIP/2.0/UDP 10.42.0.10:5060;branch=z9hG4bK-"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx * 100 + cseq);
    p = appendLit!"\r\nFrom: <sip:alice@atlanta.glorp.net>;tag=ftag"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"\r\nTo: <sip:bob@sip.glorp.net>;tag=ttag"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"\r\nCall-ID: call-"(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, callIdx);
    p = appendLit!"@10.42.0.10\r\nCSeq: "(g_msg_buf.ptr, p);
    p = appendUint(g_msg_buf.ptr, p, cseq);
    p = appendLit!" "(g_msg_buf.ptr, p);
    p = appendBytes(g_msg_buf.ptr, p, cseqMethod.ptr, cast(uint)cseqMethod.length);
    p = appendLit!"\r\n"(g_msg_buf.ptr, p);

    if (sdpLen > 0) {
        p = appendLit!"Content-Type: application/sdp\r\nContent-Length: "(g_msg_buf.ptr, p);
        p = appendUint(g_msg_buf.ptr, p, sdpLen);
        p = appendLit!"\r\n\r\n"(g_msg_buf.ptr, p);
        foreach (k; 0 .. sdpLen) g_msg_buf[p + k] = g_sdp_buf[k];
        p += sdpLen;
    } else {
        p = appendLit!"Content-Length: 0\r\n\r\n"(g_msg_buf.ptr, p);
    }
    return p;
}

extern(C) ulong benchmark() {
    g_dialogs.reset();
    ulong h = 14695981039346656037UL;

    SipMessage msg;
    OfferAnswerResult oa;
    uint consumed;

    foreach (callIdx; 0 .. 32u) {
        bool compact = (callIdx & 1) == 1;

        // 1. INVITE with SDP offer (+ occasional UDP retransmit)
        uint offerLen = buildOfferSdp(callIdx, false);
        uint msgLen = buildSipRequest("INVITE", callIdx, 1, "INVITE", compact, offerLen);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed) || consumed != msgLen) return 0xDEAD0001UL;
        if (!g_dialogs.processMessage(&msg, oa)) return 0xDEAD0002UL;

        if ((callIdx & 7) == 0) {
            if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0003UL;
            if (!g_dialogs.processMessage(&msg, oa)) return 0xDEAD0004UL;
        }

        // 2. 100 Trying & 180 Ringing
        msgLen = buildSipResponse(100, "Trying", callIdx, 1, "INVITE", 0);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0005UL;
        g_dialogs.processMessage(&msg, oa);

        msgLen = buildSipResponse(180, "Ringing", callIdx, 1, "INVITE", 0);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0006UL;
        g_dialogs.processMessage(&msg, oa);

        // Busy reject every 16th call
        if ((callIdx & 15) == 15) {
            msgLen = buildSipResponse(486, "Busy Here", callIdx, 1, "INVITE", 0);
            if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0007UL;
            g_dialogs.processMessage(&msg, oa);
            continue;
        }

        // 3. 183 Session Progress with early SDP answer
        uint earlyLen = buildAnswerSdp(callIdx, true);
        msgLen = buildSipResponse(183, "Session Progress", callIdx, 1, "INVITE", earlyLen);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0008UL;
        g_dialogs.processMessage(&msg, oa);
        h = fnv64(h, oa.intersectedCount);
        h = fnv64(h, oa.icePairHash);

        // 4. 200 OK with final SDP answer + ACK
        uint ansLen = buildAnswerSdp(callIdx, false);
        msgLen = buildSipResponse(200, "OK", callIdx, 1, "INVITE", ansLen);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0009UL;
        g_dialogs.processMessage(&msg, oa);
        foreach (ci; 0 .. oa.intersectedCount) {
            auto ic = &oa.codecs[ci];
            h = fnv64(h, (cast(ulong)ic.offerPt << 48) | (cast(ulong)ic.answerPt << 32) | ic.encHash);
            h = fnv64(h, (cast(ulong)ic.clockRate << 8) | ic.negotiatedDir);
        }

        msgLen = buildSipRequest("ACK", callIdx, 1, "ACK", compact, 0);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0010UL;
        g_dialogs.processMessage(&msg, oa);

        // 5. Re-INVITE -> 200 OK -> ACK -> BYE -> 200 OK
        uint reLen = buildOfferSdp(callIdx, true);
        msgLen = buildSipRequest("INVITE", callIdx, 2, "INVITE", compact, reLen);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0011UL;
        g_dialogs.processMessage(&msg, oa);

        ansLen = buildAnswerSdp(callIdx, false);
        msgLen = buildSipResponse(200, "OK", callIdx, 2, "INVITE", ansLen);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0012UL;
        g_dialogs.processMessage(&msg, oa);
        h = fnv64(h, oa.intersectedCount ^ oa.icePairHash);

        msgLen = buildSipRequest("BYE", callIdx, 3, "BYE", compact, 0);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0013UL;
        g_dialogs.processMessage(&msg, oa);

        msgLen = buildSipResponse(200, "OK", callIdx, 3, "BYE", 0);
        if (!parseSipMessage(g_msg_buf.ptr, msgLen, &msg, consumed)) return 0xDEAD0014UL;
        g_dialogs.processMessage(&msg, oa);
    }

    h = fnv64(h, g_dialogs.activeCount);
    h = fnv64(h, g_dialogs.totalTransitions);
    foreach (i; 0 .. DIALOG_CAP) {
        if (g_dialogs.slots[i].occupied) {
            auto e = &g_dialogs.slots[i];
            h = fnv64(h, (cast(ulong)e.state << 32) | (e.negotiatedCodecs << 16) | e.retransmits);
            h = fnv64(h, e.icePairHash);
        }
    }
    return h;
}
