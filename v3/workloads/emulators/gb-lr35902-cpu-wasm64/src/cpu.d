module cpu;

import memory;

enum ubyte FLAG_Z = 0x80;
enum ubyte FLAG_N = 0x40;
enum ubyte FLAG_H = 0x20;
enum ubyte FLAG_C = 0x10;

struct Lr35902 {
    ubyte a, f;
    ubyte b, c;
    ubyte d, e;
    ubyte h, l;
    ushort sp;
    ushort pc;

    bool ime;
    ubyte ime_delay;
    bool halted;
    bool halt_bug;
    bool stopped;
    bool exit_hit;

    uint halt_bug_triggers;
    uint irq_serviced;
    ulong instr_count;

    GbBus bus;

    void reset() nothrow @nogc {
        a = 0x01; f = 0xB0;
        b = 0x00; c = 0x13;
        d = 0x00; e = 0xD8;
        h = 0x01; l = 0x4D;
        sp = 0xFFFE;
        pc = 0x0100;
        ime = false;
        ime_delay = 0;
        halted = false;
        halt_bug = false;
        stopped = false;
        exit_hit = false;
        halt_bug_triggers = 0;
        irq_serviced = 0;
        instr_count = 0;
        bus.reset();
    }

    ushort af() const nothrow @nogc { return cast(ushort)((cast(ushort)a << 8) | (f & 0xF0)); }
    ushort bc() const nothrow @nogc { return cast(ushort)((cast(ushort)b << 8) | c); }
    ushort de() const nothrow @nogc { return cast(ushort)((cast(ushort)d << 8) | e); }
    ushort hl() const nothrow @nogc { return cast(ushort)((cast(ushort)h << 8) | l); }

    void set_af(ushort v) nothrow @nogc { a = cast(ubyte)(v >> 8); f = cast(ubyte)(v & 0xF0); }
    void set_bc(ushort v) nothrow @nogc { b = cast(ubyte)(v >> 8); c = cast(ubyte)(v & 0xFF); }
    void set_de(ushort v) nothrow @nogc { d = cast(ubyte)(v >> 8); e = cast(ubyte)(v & 0xFF); }
    void set_hl(ushort v) nothrow @nogc { h = cast(ubyte)(v >> 8); l = cast(ubyte)(v & 0xFF); }

    ubyte fetch8() nothrow @nogc {
        ubyte v = bus.read8(pc);
        if (halt_bug) {
            halt_bug = false;
        } else {
            ++pc;
        }
        return v;
    }

    ushort fetch16() nothrow @nogc {
        ubyte lo = fetch8();
        ubyte hi = fetch8();
        return cast(ushort)(lo | (cast(ushort)hi << 8));
    }

    void push16(ushort v) nothrow @nogc {
        bus.write8(--sp, cast(ubyte)(v >> 8));
        bus.write8(--sp, cast(ubyte)(v & 0xFF));
    }

    ushort pop16() nothrow @nogc {
        ubyte lo = bus.read8(sp++);
        ubyte hi = bus.read8(sp++);
        return cast(ushort)(lo | (cast(ushort)hi << 8));
    }

    ubyte get_r8(ubyte idx) nothrow @nogc {
        final switch (idx & 7) {
            case 0: return b;
            case 1: return c;
            case 2: return d;
            case 3: return e;
            case 4: return h;
            case 5: return l;
            case 6: return bus.read8(hl());
            case 7: return a;
        }
    }

    void set_r8(ubyte idx, ubyte val) nothrow @nogc {
        final switch (idx & 7) {
            case 0: b = val; break;
            case 1: c = val; break;
            case 2: d = val; break;
            case 3: e = val; break;
            case 4: h = val; break;
            case 5: l = val; break;
            case 6: bus.write8(hl(), val); break;
            case 7: a = val; break;
        }
    }

    bool handle_interrupts() nothrow @nogc {
        ubyte pending = cast(ubyte)(bus.reg_ie & bus.reg_if & 0x1F);
        if (pending == 0) return false;

        halted = false;
        stopped = false;
        if (!ime) return false;

        for (ubyte bit = 0; bit < 5; ++bit) {
            if ((pending & (1 << bit)) != 0) {
                ime = false;
                bus.reg_if &= ~cast(ubyte)(1 << bit);
                bus.tick_tcycles(8); // 2 internal wait M-cycles
                push16(pc);
                bus.tick_tcycles(4); // 1 internal M-cycle jump
                pc = cast(ushort)(0x0040 + bit * 8);
                ++irq_serviced;
                return true;
            }
        }
        return false;
    }
}
