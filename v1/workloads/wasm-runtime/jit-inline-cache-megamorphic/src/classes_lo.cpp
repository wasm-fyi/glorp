#include "classes.hpp"

namespace ic {

void init_classes_lo(const VTable **t) {
    t[0]  = &ReceiverImpl<0>::vtable;   t[1]  = &ReceiverImpl<1>::vtable;
    t[2]  = &ReceiverImpl<2>::vtable;   t[3]  = &ReceiverImpl<3>::vtable;
    t[4]  = &ReceiverImpl<4>::vtable;   t[5]  = &ReceiverImpl<5>::vtable;
    t[6]  = &ReceiverImpl<6>::vtable;   t[7]  = &ReceiverImpl<7>::vtable;
    t[8]  = &ReceiverImpl<8>::vtable;   t[9]  = &ReceiverImpl<9>::vtable;
    t[10] = &ReceiverImpl<10>::vtable;  t[11] = &ReceiverImpl<11>::vtable;
    t[12] = &ReceiverImpl<12>::vtable;  t[13] = &ReceiverImpl<13>::vtable;
    t[14] = &ReceiverImpl<14>::vtable;  t[15] = &ReceiverImpl<15>::vtable;
    t[16] = &ReceiverImpl<16>::vtable;  t[17] = &ReceiverImpl<17>::vtable;
    t[18] = &ReceiverImpl<18>::vtable;  t[19] = &ReceiverImpl<19>::vtable;
    t[20] = &ReceiverImpl<20>::vtable;  t[21] = &ReceiverImpl<21>::vtable;
    t[22] = &ReceiverImpl<22>::vtable;  t[23] = &ReceiverImpl<23>::vtable;
    t[24] = &ReceiverImpl<24>::vtable;  t[25] = &ReceiverImpl<25>::vtable;
    t[26] = &ReceiverImpl<26>::vtable;  t[27] = &ReceiverImpl<27>::vtable;
    t[28] = &ReceiverImpl<28>::vtable;  t[29] = &ReceiverImpl<29>::vtable;
    t[30] = &ReceiverImpl<30>::vtable;  t[31] = &ReceiverImpl<31>::vtable;
}

} // namespace ic
