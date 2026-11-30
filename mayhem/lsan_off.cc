// Leak detection off by default (fleet rule); ASan and UBSan stay fully active.
extern "C" int __lsan_is_turned_off() { return 1; }
