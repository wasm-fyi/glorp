module vc_buffer;

import noc_types;

@nogc nothrow:

struct InputVC {
@nogc nothrow:
    Flit[VC_DEPTH] ring;
    ubyte head;
    ubyte tail;
    ubyte count;
    ubyte state;
    ubyte out_port;
    ubyte out_vc;
    ubyte _pad0;
    ubyte _pad1;

    void reset() {
        head = 0;
        tail = 0;
        count = 0;
        state = VC_IDLE;
        out_port = PORT_LOCAL;
        out_vc = 0;
    }

    pragma(inline, true)
    bool empty() const {
        return count == 0;
    }

    pragma(inline, true)
    bool full() const {
        return count >= VC_DEPTH;
    }

    void push(const ref Flit f) {
        ring[tail] = f;
        tail = cast(ubyte)((tail + 1) & (VC_DEPTH - 1));
        count++;
        if (state == VC_IDLE && (f.flit_type == FLIT_HEAD || f.flit_type == FLIT_HEAD_TAIL)) {
            state = VC_ROUTING;
        }
    }

    pragma(inline, true)
    const(Flit)* peek() const {
        return &ring[head];
    }

    Flit pop() {
        Flit f = ring[head];
        head = cast(ubyte)((head + 1) & (VC_DEPTH - 1));
        count--;
        return f;
    }
}

struct OutputPort {
@nogc nothrow:
    ubyte[NUM_VCS] credits;
    ubyte[NUM_VCS] ovc_state;
    ubyte[NUM_VCS] owner_port;
    ubyte[NUM_VCS] owner_vc;

    void reset() {
        for (uint v = 0; v < NUM_VCS; v++) {
            credits[v] = cast(ubyte)VC_DEPTH;
            ovc_state[v] = OVC_FREE;
            owner_port[v] = 0;
            owner_vc[v] = 0;
        }
    }
}

struct LinkFlit {
    bool valid;
    Flit flit;
}

struct CreditSignal {
@nogc nothrow:
    ubyte[NUM_VCS] count;

    void reset() {
        for (uint v = 0; v < NUM_VCS; v++) {
            count[v] = 0;
        }
    }
}
