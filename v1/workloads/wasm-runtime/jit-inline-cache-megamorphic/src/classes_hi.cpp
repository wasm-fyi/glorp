#include "classes.hpp"

namespace ic {

void init_classes_hi(const VTable **t) {
    t[32] = &ReceiverImpl<32>::vtable;  t[33] = &ReceiverImpl<33>::vtable;
    t[34] = &ReceiverImpl<34>::vtable;  t[35] = &ReceiverImpl<35>::vtable;
    t[36] = &ReceiverImpl<36>::vtable;  t[37] = &ReceiverImpl<37>::vtable;
    t[38] = &ReceiverImpl<38>::vtable;  t[39] = &ReceiverImpl<39>::vtable;
    t[40] = &ReceiverImpl<40>::vtable;  t[41] = &ReceiverImpl<41>::vtable;
    t[42] = &ReceiverImpl<42>::vtable;  t[43] = &ReceiverImpl<43>::vtable;
    t[44] = &ReceiverImpl<44>::vtable;  t[45] = &ReceiverImpl<45>::vtable;
    t[46] = &ReceiverImpl<46>::vtable;  t[47] = &ReceiverImpl<47>::vtable;
    t[48] = &ReceiverImpl<48>::vtable;  t[49] = &ReceiverImpl<49>::vtable;
    t[50] = &ReceiverImpl<50>::vtable;  t[51] = &ReceiverImpl<51>::vtable;
    t[52] = &ReceiverImpl<52>::vtable;  t[53] = &ReceiverImpl<53>::vtable;
    t[54] = &ReceiverImpl<54>::vtable;  t[55] = &ReceiverImpl<55>::vtable;
    t[56] = &ReceiverImpl<56>::vtable;  t[57] = &ReceiverImpl<57>::vtable;
    t[58] = &ReceiverImpl<58>::vtable;  t[59] = &ReceiverImpl<59>::vtable;
    t[60] = &ReceiverImpl<60>::vtable;  t[61] = &ReceiverImpl<61>::vtable;
    t[62] = &ReceiverImpl<62>::vtable;  t[63] = &ReceiverImpl<63>::vtable;
}

} // namespace ic
