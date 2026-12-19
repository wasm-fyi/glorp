module dialog_table;

import simd_scan;
import sip_parser;
import sdp;

@nogc nothrow:

enum DialogState : ubyte {
    EMPTY = 0,
    CALLING = 1,
    PROCEEDING = 2,
    EARLY_MEDIA = 3,
    CONFIRMED = 4,
    TERMINATING = 5,
    TERMINATED = 6,
    FAILED = 7,
}

enum uint DIALOG_CAP = 128; // power of 2
enum uint DIALOG_MASK = DIALOG_CAP - 1;

struct DialogEntry {
    bool occupied;
    uint callIdHash;
    uint fromTagHash;
    uint toTagHash;
    uint lastBranchHash;
    uint lastCseq;
    DialogState state;
    uint rxRequests;
    uint rxResponses;
    uint retransmits;
    uint negotiatedCodecs;
    uint icePairHash;
    SdpSession lastOffer;
    bool hasOffer;
}

struct DialogTable {
    @nogc nothrow:
    DialogEntry[DIALOG_CAP] slots;
    uint activeCount;
    uint totalTransitions;

    void reset() {
        foreach (i; 0 .. DIALOG_CAP) {
            slots[i].occupied = false;
            slots[i].state = DialogState.EMPTY;
            slots[i].hasOffer = false;
        }
        activeCount = 0;
        totalTransitions = 0;
    }

    DialogEntry* getOrInsert(uint callIdHash, out bool inserted) {
        inserted = false;
        uint idx = callIdHash & DIALOG_MASK;
        foreach (step; 0 .. DIALOG_CAP) {
            DialogEntry* e = &slots[idx];
            if (!e.occupied) {
                e.occupied = true;
                e.callIdHash = callIdHash;
                e.fromTagHash = 0;
                e.toTagHash = 0;
                e.lastBranchHash = 0;
                e.lastCseq = 0;
                e.state = DialogState.CALLING;
                e.rxRequests = 0;
                e.rxResponses = 0;
                e.retransmits = 0;
                e.negotiatedCodecs = 0;
                e.icePairHash = 0;
                e.hasOffer = false;
                activeCount++;
                inserted = true;
                return e;
            }
            if (e.callIdHash == callIdHash) {
                return e;
            }
            idx = (idx + 1) & DIALOG_MASK;
        }
        return null;
    }

    bool processMessage(const(SipMessage)* msg, ref OfferAnswerResult oaOut) {
        oaOut.matchedMedia = 0;
        oaOut.intersectedCount = 0;
        oaOut.icePairHash = 0;

        if (msg.callId.len == 0) return false;
        uint cidH = hashSlice(msg.callId);
        bool inserted;
        DialogEntry* d = getOrInsert(cidH, inserted);
        if (d is null) return false;

        uint brH = hashSlice(msg.viaBranch);
        if (msg.isRequest) {
            d.rxRequests++;
            if (msg.method == SipMethod.INVITE) {
                if (!inserted && d.lastCseq == msg.cseqNum && d.lastBranchHash == brH) {
                    d.retransmits++;
                } else {
                    d.lastCseq = msg.cseqNum;
                    d.lastBranchHash = brH;
                    if (msg.fromTag.len > 0) d.fromTagHash = hashSlice(msg.fromTag);
                    if (d.state != DialogState.CONFIRMED) d.state = DialogState.CALLING;
                }
                if (msg.bodyLen > 0) {
                    if (parseSdp(msg.bodyPtr, msg.bodyLen, &d.lastOffer)) {
                        d.hasOffer = true;
                    }
                }
            } else if (msg.method == SipMethod.ACK) {
                if (d.state == DialogState.CONFIRMED || d.state == DialogState.EARLY_MEDIA) {
                    d.state = DialogState.CONFIRMED;
                }
            } else if (msg.method == SipMethod.BYE) {
                d.lastCseq = msg.cseqNum;
                d.state = DialogState.TERMINATING;
            } else if (msg.method == SipMethod.CANCEL) {
                d.state = DialogState.FAILED;
            }
        } else {
            d.rxResponses++;
            if (msg.toTag.len > 0) d.toTagHash = hashSlice(msg.toTag);

            if (msg.statusCode >= 100 && msg.statusCode < 200) {
                if (msg.statusCode == 183 && msg.bodyLen > 0) {
                    d.state = DialogState.EARLY_MEDIA;
                    SdpSession ans;
                    if (d.hasOffer && parseSdp(msg.bodyPtr, msg.bodyLen, &ans)) {
                        intersectOfferAnswer(&d.lastOffer, &ans, &oaOut);
                        d.negotiatedCodecs = oaOut.intersectedCount;
                        d.icePairHash = oaOut.icePairHash;
                    }
                } else if (d.state == DialogState.CALLING) {
                    d.state = DialogState.PROCEEDING;
                }
            } else if (msg.statusCode >= 200 && msg.statusCode < 300) {
                if (msg.cseqMethod == SipMethod.INVITE) {
                    d.state = DialogState.CONFIRMED;
                    if (msg.bodyLen > 0) {
                        SdpSession ans;
                        if (d.hasOffer && parseSdp(msg.bodyPtr, msg.bodyLen, &ans)) {
                            intersectOfferAnswer(&d.lastOffer, &ans, &oaOut);
                            d.negotiatedCodecs = oaOut.intersectedCount;
                            d.icePairHash = oaOut.icePairHash;
                        }
                    }
                } else if (msg.cseqMethod == SipMethod.BYE) {
                    d.state = DialogState.TERMINATED;
                }
            } else if (msg.statusCode >= 400) {
                d.state = DialogState.FAILED;
            }
        }
        totalTransitions++;
        return true;
    }
}
