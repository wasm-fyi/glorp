module sdp;

import simd_scan;

@nogc nothrow:

enum MediaKind : ubyte {
    AUDIO = 0,
    VIDEO = 1,
    APPLICATION = 2,
    OTHER = 3,
}

enum MediaDir : ubyte {
    SENDRECV = 0,
    SENDONLY = 1,
    RECVONLY = 2,
    INACTIVE = 3,
}

enum uint MAX_CODECS = 12;
enum uint MAX_MEDIA = 4;

struct SdpCodec {
    ushort pt;
    ushort channels;
    uint clockRate;
    StrSlice encoding;
    StrSlice fmtp;
    bool hasRtpmap;
}

struct SdpMedia {
    MediaKind kind;
    ushort port;
    MediaDir dir;
    StrSlice proto;
    StrSlice mid;
    StrSlice iceUfrag;
    StrSlice icePwd;
    StrSlice fingerprint;
    uint candidateCount;
    uint codecCount;
    SdpCodec[MAX_CODECS] codecs;
}

struct SdpSession {
    uint version_;
    uint sessIdHash;
    uint sessVer;
    StrSlice connectionAddr;
    StrSlice sessionIceUfrag;
    StrSlice sessionIcePwd;
    MediaDir sessionDir;
    uint mediaCount;
    SdpMedia[MAX_MEDIA] media;
}

struct IntersectedCodec {
    MediaKind kind;
    ushort offerPt;
    ushort answerPt;
    uint clockRate;
    ushort channels;
    MediaDir negotiatedDir;
    uint encHash;
    uint iceUfragHash;
}

struct OfferAnswerResult {
    uint matchedMedia;
    uint intersectedCount;
    IntersectedCodec[16] codecs;
    uint icePairHash;
}

private void initMediaDefaults(SdpMedia* m, MediaDir sessDir) {
    m.kind = MediaKind.OTHER;
    m.port = 0;
    m.dir = sessDir;
    m.proto = StrSlice(null, 0);
    m.mid = StrSlice(null, 0);
    m.iceUfrag = StrSlice(null, 0);
    m.icePwd = StrSlice(null, 0);
    m.fingerprint = StrSlice(null, 0);
    m.candidateCount = 0;
    m.codecCount = 0;
}

private void setStaticCodecDefaults(SdpCodec* c) {
    if (c.pt == 0) {
        c.encoding = StrSlice(cast(const(ubyte)*)"PCMU".ptr, 4);
        c.clockRate = 8000;
        c.channels = 1;
        c.hasRtpmap = true;
    } else if (c.pt == 8) {
        c.encoding = StrSlice(cast(const(ubyte)*)"PCMA".ptr, 4);
        c.clockRate = 8000;
        c.channels = 1;
        c.hasRtpmap = true;
    } else if (c.pt == 9) {
        c.encoding = StrSlice(cast(const(ubyte)*)"G722".ptr, 4);
        c.clockRate = 8000;
        c.channels = 1;
        c.hasRtpmap = true;
    }
}

private int findCodecByPt(SdpMedia* m, ushort pt) {
    foreach (i; 0 .. m.codecCount) {
        if (m.codecs[i].pt == pt) return cast(int)i;
    }
    return -1;
}

private StrSlice nextToken(ref StrSlice rest) {
    uint b = 0;
    while (b < rest.len && (rest.ptr[b] == ' ' || rest.ptr[b] == '\t')) b++;
    uint e = b;
    while (e < rest.len && rest.ptr[e] != ' ' && rest.ptr[e] != '\t') e++;
    StrSlice tok = StrSlice(rest.ptr + b, e - b);
    rest = StrSlice(rest.ptr + e, rest.len - e);
    return tok;
}

bool parseSdp(const(ubyte)* buf, uint len, SdpSession* s) {
    s.version_ = 0;
    s.sessIdHash = 0;
    s.sessVer = 0;
    s.connectionAddr = StrSlice(null, 0);
    s.sessionIceUfrag = StrSlice(null, 0);
    s.sessionIcePwd = StrSlice(null, 0);
    s.sessionDir = MediaDir.SENDRECV;
    s.mediaCount = 0;

    int curMedia = -1;
    uint pos = 0;
    while (pos < len) {
        int nl = simdFindByte(buf + pos, len - pos, '\n');
        uint lineEnd = (nl >= 0) ? (pos + cast(uint)nl) : len;
        uint cleanEnd = lineEnd;
        if (cleanEnd > pos && buf[cleanEnd - 1] == '\r') cleanEnd--;
        uint lineLen = cleanEnd - pos;
        const(ubyte)* line = buf + pos;
        pos = (nl >= 0) ? (lineEnd + 1) : len;

        if (lineLen < 2 || line[1] != '=') continue;
        ubyte key = line[0];
        StrSlice val = StrSlice(line + 2, lineLen - 2);

        if (key == 'v') {
            bool ok;
            s.version_ = parseUint(trimWs(val), ok);
        } else if (key == 'o') {
            StrSlice r = val;
            nextToken(r); // username
            StrSlice sid = nextToken(r);
            StrSlice sver = nextToken(r);
            s.sessIdHash = hashSlice(sid);
            bool ok;
            s.sessVer = parseUint(sver, ok);
        } else if (key == 'c') {
            StrSlice r = val;
            nextToken(r); // IN
            nextToken(r); // IP4/IP6
            s.connectionAddr = nextToken(r);
        } else if (key == 'm') {
            if (s.mediaCount >= MAX_MEDIA) continue;
            curMedia = cast(int)s.mediaCount;
            s.mediaCount++;
            SdpMedia* m = &s.media[curMedia];
            initMediaDefaults(m, s.sessionDir);

            StrSlice r = val;
            StrSlice mtype = nextToken(r);
            if (eqCaseLit(mtype, "audio".ptr, 5)) m.kind = MediaKind.AUDIO;
            else if (eqCaseLit(mtype, "video".ptr, 5)) m.kind = MediaKind.VIDEO;
            else if (eqCaseLit(mtype, "application".ptr, 11)) m.kind = MediaKind.APPLICATION;

            StrSlice portTok = nextToken(r);
            bool ok;
            m.port = cast(ushort)parseUint(portTok, ok);
            m.proto = nextToken(r);

            while (m.codecCount < MAX_CODECS) {
                StrSlice fmt = nextToken(r);
                if (fmt.len == 0) break;
                uint pt = parseUint(fmt, ok);
                if (ok) {
                    SdpCodec* c = &m.codecs[m.codecCount++];
                    c.pt = cast(ushort)pt;
                    c.channels = 1;
                    c.clockRate = 0;
                    c.encoding = StrSlice(null, 0);
                    c.fmtp = StrSlice(null, 0);
                    c.hasRtpmap = false;
                    setStaticCodecDefaults(c);
                }
            }
        } else if (key == 'a') {
            if (eqCaseLit(val, "sendrecv".ptr, 8)) {
                if (curMedia >= 0) s.media[curMedia].dir = MediaDir.SENDRECV;
                else s.sessionDir = MediaDir.SENDRECV;
            } else if (eqCaseLit(val, "sendonly".ptr, 8)) {
                if (curMedia >= 0) s.media[curMedia].dir = MediaDir.SENDONLY;
                else s.sessionDir = MediaDir.SENDONLY;
            } else if (eqCaseLit(val, "recvonly".ptr, 8)) {
                if (curMedia >= 0) s.media[curMedia].dir = MediaDir.RECVONLY;
                else s.sessionDir = MediaDir.RECVONLY;
            } else if (eqCaseLit(val, "inactive".ptr, 8)) {
                if (curMedia >= 0) s.media[curMedia].dir = MediaDir.INACTIVE;
                else s.sessionDir = MediaDir.INACTIVE;
            } else if (startsWithCase(val, "ice-ufrag:".ptr, 10)) {
                StrSlice uv = trimWs(StrSlice(val.ptr + 10, val.len - 10));
                if (curMedia >= 0) s.media[curMedia].iceUfrag = uv;
                else s.sessionIceUfrag = uv;
            } else if (startsWithCase(val, "ice-pwd:".ptr, 8)) {
                StrSlice pv = trimWs(StrSlice(val.ptr + 8, val.len - 8));
                if (curMedia >= 0) s.media[curMedia].icePwd = pv;
                else s.sessionIcePwd = pv;
            } else if (startsWithCase(val, "fingerprint:".ptr, 12) && curMedia >= 0) {
                s.media[curMedia].fingerprint = trimWs(StrSlice(val.ptr + 12, val.len - 12));
            } else if (startsWithCase(val, "mid:".ptr, 4) && curMedia >= 0) {
                s.media[curMedia].mid = trimWs(StrSlice(val.ptr + 4, val.len - 4));
            } else if (startsWithCase(val, "candidate:".ptr, 10) && curMedia >= 0) {
                s.media[curMedia].candidateCount++;
            } else if (startsWithCase(val, "rtpmap:".ptr, 7) && curMedia >= 0) {
                // a=rtpmap:<payload> <encoding>/<clock>[/<channels>]
                SdpMedia* m = &s.media[curMedia];
                StrSlice r = StrSlice(val.ptr + 7, val.len - 7);
                StrSlice ptTok = nextToken(r);
                StrSlice encTok = nextToken(r);
                bool ok;
                uint pt = parseUint(ptTok, ok);
                if (ok) {
                    int cidx = findCodecByPt(m, cast(ushort)pt);
                    if (cidx >= 0) {
                        SdpCodec* c = &m.codecs[cidx];
                        int sl1 = simdFindByte(encTok.ptr, encTok.len, '/');
                        if (sl1 > 0) {
                            c.encoding = StrSlice(encTok.ptr, cast(uint)sl1);
                            StrSlice after1 = StrSlice(encTok.ptr + sl1 + 1, encTok.len - cast(uint)sl1 - 1);
                            int sl2 = simdFindByte(after1.ptr, after1.len, '/');
                            if (sl2 > 0) {
                                c.clockRate = parseUint(StrSlice(after1.ptr, cast(uint)sl2), ok);
                                uint ch = parseUint(StrSlice(after1.ptr + sl2 + 1, after1.len - cast(uint)sl2 - 1), ok);
                                c.channels = ok ? cast(ushort)ch : 1;
                            } else {
                                c.clockRate = parseUint(after1, ok);
                                c.channels = 1;
                            }
                            c.hasRtpmap = true;
                        }
                    }
                }
            } else if (startsWithCase(val, "fmtp:".ptr, 5) && curMedia >= 0) {
                SdpMedia* m = &s.media[curMedia];
                StrSlice r = StrSlice(val.ptr + 5, val.len - 5);
                StrSlice ptTok = nextToken(r);
                bool ok;
                uint pt = parseUint(ptTok, ok);
                if (ok) {
                    int cidx = findCodecByPt(m, cast(ushort)pt);
                    if (cidx >= 0) {
                        m.codecs[cidx].fmtp = trimWs(r);
                    }
                }
            }
        }
    }
    return s.mediaCount > 0;
}

private MediaDir negotiateDir(MediaDir offerDir, MediaDir ansDir) {
    if (offerDir == MediaDir.INACTIVE || ansDir == MediaDir.INACTIVE) return MediaDir.INACTIVE;
    if (offerDir == MediaDir.SENDONLY && ansDir == MediaDir.RECVONLY) return MediaDir.SENDONLY;
    if (offerDir == MediaDir.RECVONLY && ansDir == MediaDir.SENDONLY) return MediaDir.RECVONLY;
    if (offerDir == MediaDir.SENDRECV) return ansDir;
    return MediaDir.SENDRECV;
}

/// RFC 3264 Offer/Answer media & codec intersection + ICE-ufrag extraction.
void intersectOfferAnswer(const(SdpSession)* offer, const(SdpSession)* answer, OfferAnswerResult* res) {
    res.matchedMedia = 0;
    res.intersectedCount = 0;
    res.icePairHash = 0;

    uint nMedia = (offer.mediaCount < answer.mediaCount) ? offer.mediaCount : answer.mediaCount;
    foreach (mi; 0 .. nMedia) {
        const(SdpMedia)* om = &offer.media[mi];
        const(SdpMedia)* am = &answer.media[mi];
        if (om.kind != am.kind || om.port == 0 || am.port == 0) continue;

        res.matchedMedia++;
        MediaDir negDir = negotiateDir(om.dir, am.dir);

        StrSlice ou = (om.iceUfrag.len > 0) ? om.iceUfrag : offer.sessionIceUfrag;
        StrSlice au = (am.iceUfrag.len > 0) ? am.iceUfrag : answer.sessionIceUfrag;
        uint uHash = hashSlice(ou) ^ (hashSlice(au) * 2654435761u);
        res.icePairHash ^= uHash;

        foreach (oi; 0 .. om.codecCount) {
            const(SdpCodec)* oc = &om.codecs[oi];
            if (!oc.hasRtpmap) continue;
            foreach (ai; 0 .. am.codecCount) {
                const(SdpCodec)* ac = &am.codecs[ai];
                if (!ac.hasRtpmap) continue;
                if (oc.clockRate == ac.clockRate && oc.channels == ac.channels && eqCaseSlice(oc.encoding, ac.encoding)) {
                    if (res.intersectedCount < 16) {
                        IntersectedCodec* ic = &res.codecs[res.intersectedCount++];
                        ic.kind = om.kind;
                        ic.offerPt = oc.pt;
                        ic.answerPt = ac.pt;
                        ic.clockRate = oc.clockRate;
                        ic.channels = oc.channels;
                        ic.negotiatedDir = negDir;
                        ic.encHash = hashSliceLower(oc.encoding);
                        ic.iceUfragHash = uHash;
                    }
                    break;
                }
            }
        }
    }
}
