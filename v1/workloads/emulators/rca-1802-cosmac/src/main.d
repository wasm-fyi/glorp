module main;

import cosmac;
import program;

@nogc nothrow:

__gshared Cosmac1802 g_cpu;

ulong fnv1aU64(ulong h, ulong v)
{
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

extern (C) ulong benchmark()
{
    ulong hash = 0xcbf2_9ce4_8422_2325UL;

    // Run 3 deterministic configurations with varying interrupt timing and EF states
    for (uint run = 0; run < 3; run++)
    {
        loadCosmacProgram(&g_cpu);
        g_cpu.ef[0] = cast(ubyte)((run & 1) ^ 1);
        g_cpu.ef[1] = cast(ubyte)(run & 1);
        g_cpu.inPorts[1] = cast(ubyte)(0x5A + run * 0x11);
        g_cpu.inPorts[2] = cast(ubyte)(0xA3 ^ (run * 0x25));

        uint steps = 0;
        while (steps < 25000 && !g_cpu.idle)
        {
            if (steps == 120 + run * 60)
                g_cpu.triggerInterrupt();
            g_cpu.step();
            steps++;
        }

        if (!g_cpu.idle)
            return 0xdead_0001UL + run;

        // Verify bubble sort at 0x0800..0x080F is strictly non-decreasing
        for (ushort i = 0; i < 15; i++)
        {
            if (g_cpu.ram[0x0800 + i] > g_cpu.ram[0x0801 + i])
                return 0xdead_0010UL + i;
        }

        // Verify Fibonacci F(15) == 610 (0x0262) at 0x0840 + 30
        ushort f15 = cast(ushort)((cast(ushort)g_cpu.ram[0x085E] << 8) | g_cpu.ram[0x085F]);
        if (f15 != 610)
            return 0xdead_0020UL + f15;

        // Verify ISR ran at least once
        if (g_cpu.irqCount == 0 || g_cpu.r[9] == 0)
            return 0xdead_0030UL;

        // Hash CPU registers, flags, I/O ports, and memory outputs
        for (size_t i = 0; i < 16; i++)
            hash = fnv1aU64(hash, g_cpu.r[i]);
        hash = fnv1aU64(hash, (cast(ulong)g_cpu.d << 24) | (cast(ulong)g_cpu.df << 16) | (cast(ulong)g_cpu.p << 8) | g_cpu.x);
        hash = fnv1aU64(hash, (cast(ulong)g_cpu.t << 16) | (cast(ulong)g_cpu.q << 8) | g_cpu.ie);
        hash = fnv1aU64(hash, (cast(ulong)g_cpu.cycles << 16) | g_cpu.ioEvents);
        for (size_t i = 1; i <= 3; i++)
            hash = fnv1aU64(hash, g_cpu.outPorts[i]);
        for (ushort i = 0x0800; i < 0x08A0; i++)
            hash = fnv1aU64(hash, g_cpu.ram[i]);
    }

    return hash;
}
