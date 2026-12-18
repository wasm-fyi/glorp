module main;

import mcs51;
import decoder;
import firmware;

Mcs51 g_mcu;

fn ulong fnv_mix(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    g_mcu.reset();
    firmware::load_firmware(&g_mcu);

    uint steps = 0;
    while (!g_mcu.halted && steps < 10000)
    {
        decoder::step_mcu(&g_mcu);
        steps++;
    }

    ulong h = 14695981039346656037;
    h = fnv_mix(h, g_mcu.halted ? 1 : 0);
    h = fnv_mix(h, g_mcu.cycles);
    h = fnv_mix(h, (ulong)g_mcu.irq_count);
    h = fnv_mix(h, (ulong)g_mcu.pc);
    h = fnv_mix(h, (ulong)g_mcu.dptr());
    h = fnv_mix(h, (ulong)g_mcu.acc());

    for (int i = 0; i < 128; i++)
    {
        h = fnv_mix(h, (ulong)g_mcu.iram[i]);
        h = fnv_mix(h, (ulong)g_mcu.sfr[i]);
    }
    for (int i = 0; i < 64; i++)
    {
        h = fnv_mix(h, (ulong)g_mcu.xdata[0x0200 + i]);
    }
    return h;
}
