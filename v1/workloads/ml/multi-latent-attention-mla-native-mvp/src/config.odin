package main

N_LAYERS    :: 2
D_MODEL     :: 128
N_HEADS     :: 8
D_Q_LATENT  :: 48
D_KV_LATENT :: 32
D_NOPE      :: 16
D_ROPE      :: 16
D_VAL       :: 16
D_FFN       :: 256
PREFILL_LEN :: 24
DECODE_LEN  :: 24
MAX_SEQ     :: PREFILL_LEN + DECODE_LEN
VOCAB_SIZE  :: 128

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32
