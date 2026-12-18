const std = @import("std");
const AvrMcu = @import("avr.zig").AvrMcu;
const installFirmware = @import("firmware.zig").installFirmware;

var g_mcu: AvrMcu = .{};
var g_flash_ready: bool = false;

export fn benchmark() u64 {
    if (!g_flash_ready) {
        installFirmware(&g_mcu);
        g_flash_ready = true;
    }
    g_mcu.resetExecution();

    var budget: u32 = 200_000;
    while (!g_mcu.halted and budget > 0) : (budget -= 1) {
        g_mcu.step();
    }

    // Verify firmware completed cleanly, SREG self-test passed (0x0102 == 0xA5), and Timer0 ISRs fired
    if (!g_mcu.halted) return 0;
    if (g_mcu.sram[0x02] != 0xA5) return 0;
    if (g_mcu.sram[0x00] == 0 or g_mcu.sram[0x01] == 0) return 0;
    if (g_mcu.timer0.pwm_high_ticks == 0) return 0;

    var hasher = std.hash.XxHash64.init(0x0328_A7E4_2026_0001);
    hasher.update(&g_mcu.regs);
    hasher.update(&g_mcu.sram);
    hasher.update(&g_mcu.io_ports);
    hasher.update(std.mem.asBytes(&g_mcu.timer0.pwm_high_ticks));
    hasher.update(std.mem.asBytes(&g_mcu.isr_count));
    hasher.update(std.mem.asBytes(&g_mcu.cycles));
    return hasher.final();
}
