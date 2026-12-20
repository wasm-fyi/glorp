module main

import math

__global (
    wav []u8
)

fn write16(position int, value u16) {
    wav[position] = u8(value)
    wav[position + 1] = u8(value >> 8)
}

fn write32(position int, value u32) {
    wav[position] = u8(value)
    wav[position + 1] = u8(value >> 8)
    wav[position + 2] = u8(value >> 16)
    wav[position + 3] = u8(value >> 24)
}

fn read16(position int) u16 {
    return u16(wav[position]) | (u16(wav[position + 1]) << 8)
}

fn read32(position int) u32 {
    return u32(wav[position]) | (u32(wav[position + 1]) << 8) | (u32(wav[position + 2]) << 16) | (u32(wav[position + 3]) << 24)
}

fn write_wave(frames int, pad int, take int) int {
    write32(0, 0x46464952)
    write32(8, 0x45564157)
    write32(12, 0x20746d66)
    write32(16, 16)
    write16(20, 1)
    write16(22, 2)
    write32(24, 48000)
    write32(28, 192000)
    write16(32, 4)
    write16(34, 16)
    write32(36, 0x4b4e554a)
    write32(40, u32(pad))
    start := 44 + pad + pad % 2
    write32(start, 0x61746164)
    write32(start + 4, u32(frames * 4))
    for frame in 0 .. frames {
        left := ((frame * 137 + take * 91) % 17001 - 8500) * (1 + frame / 101 % 3)
        right := ((frame * 77 + take * 47) % 15001 - 7500) * (1 + frame / 157 % 4)
        offset := start + 8 + 4 * frame
        write16(offset, u16(i16(left)))
        write16(offset + 2, u16(i16(right)))
    }
    end := start + 8 + frames * 4
    write32(4, u32(end - 8))
    return end
}

fn meter(size int, input_digest int) int {
    if read32(0) != 0x46464952 ||
        read32(8) != 0x45564157 {
        return -1
    }
    mut channels := 0
    mut offset := 12
    mut digest := input_digest
    for offset + 8 <= size {
        tag := read32(offset)
        length := int(read32(offset + 4))
        if length > size - offset - 8 {
            return -1
        }
        offset += 8
        if tag == 0x20746d66 {
            channels = int(read16(offset + 2))
            if channels != 2 || read16(offset + 14) != 16 {
                return -1
            }
        } else if tag == 0x61746164 && channels == 2 {
            mut square := i64(0)
            mut count := 0
            mut peak := 0
            for i in 0 .. length / 2 {
                sample := i64(i16(read16(offset + i * 2)))
                magnitude := int(if sample < 0 { -sample } else { sample })
                square += sample * sample
                count++
                if magnitude > peak {
                    peak = magnitude
                }
                if count == 128 || i + 1 == length / 2 {
                    rms := int(math.sqrt(f64(square) / f64(count)))
                    digest = (digest * 31 + rms * 7 + peak + count) % 16777213
                    square = 0
                    count = 0
                    peak = 0
                }
            }
        }
        offset += length + length % 2
    }
    return digest
}

@[export: 'benchmark']
fn benchmark() int {
    if wav.len == 0 {
        wav = []u8{len: 2800, init: 0}
    }
    mut digest := 17
    for clip in 0 .. 69 {
        size := write_wave(250 + clip * 13 % 401, clip * 7 % 21, clip)
        digest = meter(size, digest)
    }
    return digest
}
