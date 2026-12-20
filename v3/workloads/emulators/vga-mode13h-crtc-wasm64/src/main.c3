module main;

import vga_regs;
import vga_raster;

vga_regs::VgaState g_vga;

fn ulong benchmark() @export("benchmark") {
    ulong total = 0xcbf29ce484222325;
    uint[2] seeds = { 0x13579BDF, 0xCAFE2026 };

    for (uint i = 0; i < 2; i++) {
        ulong h1 = vga_raster::run_mode13h_demo(&g_vga, seeds[i]);
        total = vga_raster::fnv64(total, h1);
        total = vga_raster::fnv64(total, g_vga.cpu_writes);
        total = vga_raster::fnv64(total, g_vga.scanlines_drawn);

        ulong h2 = vga_raster::run_modex_demo(&g_vga, seeds[i]);
        total = vga_raster::fnv64(total, h2);
        total = vga_raster::fnv64(total, g_vga.cpu_reads);
        total = vga_raster::fnv64(total, g_vga.latch_blits);
        total = vga_raster::fnv64(total, g_vga.scanlines_drawn);
    }

    return total;
}
