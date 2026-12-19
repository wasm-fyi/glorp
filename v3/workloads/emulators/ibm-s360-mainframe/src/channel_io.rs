use crate::cpu::{CcwFlags, CpuS360, DASD_SIZE};

const CMD_WRITE: u8 = 0x01;
const CMD_READ: u8  = 0x02;
const CMD_NOP: u8   = 0x03;
const CMD_SENSE: u8 = 0x04;
const CMD_TIC: u8   = 0x08;
const CMD_SEEK: u8  = 0x07;

/// Execute S/360 Channel Program starting from CAW at main storage 0x0048.
/// Writes CSW (Channel Status Word) at 0x0040 and sets PSW.CC = 0 on success.
pub fn exec_sio(cpu: &mut CpuS360, _dev: u32) {
    let caw = cpu.read_u32(0x0048);
    let mut ccw_addr = caw & 0x00FF_FFFF;
    let mut steps = 0usize;
    let mut prev_cmd = CMD_NOP;

    while steps < 64 {
        steps += 1;
        let hi = cpu.read_u32(ccw_addr);
        let lo = cpu.read_u32(ccw_addr + 4);

        let cmd = ((hi >> 24) & 0xFF) as u8;
        let data_addr = hi & 0x00FF_FFFF;
        let flags = CcwFlags::from_bits_truncate(((lo >> 24) & 0xFF) as u8);
        let count = (lo & 0xFFFF) as usize;

        cpu.ccw_io_ops += 1;

        if cmd == CMD_TIC {
            ccw_addr = data_addr;
            continue;
        }

        let effective_cmd = if prev_cmd != CMD_NOP && flags.contains(CcwFlags::CD) {
            prev_cmd
        } else {
            cmd
        };

        if !flags.contains(CcwFlags::SKIP) {
            match effective_cmd {
                CMD_SEEK => {
                    let pos = cpu.read_u32(data_addr) as usize;
                    cpu.dasd_pos = pos % DASD_SIZE;
                }
                CMD_WRITE => {
                    for i in 0..count {
                        let b = cpu.read_u8(data_addr + i as u32);
                        let p = (cpu.dasd_pos + i) % DASD_SIZE;
                        cpu.dasd[p] = b;
                    }
                    cpu.dasd_pos = (cpu.dasd_pos + count) % DASD_SIZE;
                }
                CMD_READ => {
                    for i in 0..count {
                        let p = (cpu.dasd_pos + i) % DASD_SIZE;
                        let b = cpu.dasd[p];
                        cpu.write_u8(data_addr + i as u32, b);
                    }
                    cpu.dasd_pos = (cpu.dasd_pos + count) % DASD_SIZE;
                }
                CMD_SENSE => {
                    // Write 4-byte sense status (device ready, online, pos)
                    cpu.write_u32(data_addr, (cpu.dasd_pos as u32) | 0x8000_0000);
                }
                _ => {}
            }
        }

        if flags.contains(CcwFlags::CD) || flags.contains(CcwFlags::CC) {
            if flags.contains(CcwFlags::CD) {
                prev_cmd = effective_cmd;
            } else {
                prev_cmd = CMD_NOP;
            }
            ccw_addr += 8;
        } else {
            break;
        }
    }

    // Store Channel Status Word (CSW) at 0x0040: next CCW + CE/DE status (0x0C)
    cpu.write_u32(0x0040, ccw_addr + 8);
    cpu.write_u32(0x0044, 0x0C00_0000);
    cpu.psw.cc = 0;
}
