module main;

import aces_pipeline;

@nogc nothrow:

extern(C) ulong benchmark() {
    generateWideGamutHDR();
    runACESFilmicTonemap();
    return hashTonemappedBuffer();
}
