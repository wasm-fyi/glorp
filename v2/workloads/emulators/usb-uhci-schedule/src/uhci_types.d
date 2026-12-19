module uhci_types;

// USB 1.1 PIDs (8-bit with complement upper nibble)
enum ubyte PID_OUT   = 0xE1;
enum ubyte PID_IN    = 0x69;
enum ubyte PID_SETUP = 0x2D;
enum ubyte PID_DATA0 = 0xC3;
enum ubyte PID_DATA1 = 0x4B;
enum ubyte PID_ACK   = 0xD2;
enum ubyte PID_NAK   = 0x5A;
enum ubyte PID_STALL = 0x1E;

// Link pointer flags
enum uint LINK_TERMINATE = 1u << 0;
enum uint LINK_QH        = 1u << 1;
enum uint LINK_DEPTH     = 1u << 2;
enum uint LINK_ADDR_MASK = 0xFFFFFFF0u;

// TD ctrlStatus bits
enum uint TD_ACTLEN_MASK  = 0x7FFu;
enum uint TD_BITSTUFF_ERR = 1u << 17;
enum uint TD_CRC_TIMEOUT  = 1u << 18;
enum uint TD_NAK_RCVD     = 1u << 19;
enum uint TD_BABBLE       = 1u << 20;
enum uint TD_DATA_BUF_ERR = 1u << 21;
enum uint TD_STALLED      = 1u << 22;
enum uint TD_ACTIVE       = 1u << 23;
enum uint TD_IOC          = 1u << 24;
enum uint TD_ISO          = 1u << 25;
enum uint TD_LS           = 1u << 26;
enum uint TD_CERR_SHIFT   = 27;
enum uint TD_CERR_MASK    = 3u << 27;
enum uint TD_SPD          = 1u << 29;

enum uint MAX_QHS       = 64;
enum uint MAX_TDS       = 512;
enum uint FRAME_COUNT   = 1024;
enum uint DMA_RAM_BYTES = 65536;

struct QueueHead {
    uint headLink;    // Horizontal next QH/TD
    uint elementLink; // Vertical child TD/QH
    uint tag;
    uint pad;
}

struct TransferDescriptor {
    uint linkPtr;
    uint ctrlStatus;
    uint token;
    uint bufferPtr;
}

struct UsbEndpoint {
    ubyte devAddr;
    ubyte epNum;
    ubyte dataToggle;
    ubyte kind; // 0=ctrl, 1=iso, 2=bulk, 3=intr
    uint cursor;
    uint nakPattern;
    uint txCount;
    uint rxCount;
}

pragma(inline, true)
uint tdMaxLen(uint token) nothrow @nogc {
    uint raw = (token >> 21) & 0x7FFu;
    if (raw == 0x7FFu) return 0;
    return raw + 1u;
}

pragma(inline, true)
uint encodeMaxLen(uint len) nothrow @nogc {
    if (len == 0) return 0x7FFu;
    return (len - 1u) & 0x7FFu;
}

pragma(inline, true)
uint encodeActLen(uint len) nothrow @nogc {
    if (len == 0) return 0x7FFu;
    return (len - 1u) & 0x7FFu;
}

pragma(inline, true)
uint makeToken(ubyte pid, ubyte devAddr, ubyte ep, ubyte toggle, uint maxLen) nothrow @nogc {
    return cast(uint)pid
        | ((cast(uint)devAddr & 0x7Fu) << 8)
        | ((cast(uint)ep & 0xFu) << 15)
        | ((cast(uint)toggle & 1u) << 19)
        | (encodeMaxLen(maxLen) << 21);
}
