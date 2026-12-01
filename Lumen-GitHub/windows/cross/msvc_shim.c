// The few MSVC runtime functions that Microsoft's WebView2LoaderStatic.lib expects.
// Only needed when Lumen.exe is cross-compiled with llvm-mingw (see build-exe.sh);
// a native MSVC build on Windows gets them from the Visual C++ runtime instead.
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <limits.h>

// /GS stack protection
uintptr_t __security_cookie = 0x00002B992DDFA232ull;

void __security_check_cookie(uintptr_t cookie) {
  if (cookie != __security_cookie) __fastfail(2 /* FAST_FAIL_STACK_COOKIE_CHECK_FAILURE */);
}

// Thread-safe initialisation of function-local statics ("magic statics").
// The compiler emits: if (guard > _Init_thread_epoch) { _Init_thread_header(&guard);
// if (guard == -1) { construct; _Init_thread_footer(&guard); } }
__thread int _Init_thread_epoch = INT_MIN;
static int epoch = INT_MIN;
static SRWLOCK init_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE init_done = CONDITION_VARIABLE_INIT;

void _Init_thread_header(int *guard) {
  AcquireSRWLockExclusive(&init_lock);
  while (*guard == -1) SleepConditionVariableSRW(&init_done, &init_lock, INFINITE, 0);
  if (*guard == 0) *guard = -1;           // this thread constructs the object
  else _Init_thread_epoch = epoch;        // already constructed
  ReleaseSRWLockExclusive(&init_lock);
}

void _Init_thread_footer(int *guard) {
  AcquireSRWLockExclusive(&init_lock);
  *guard = ++epoch;
  _Init_thread_epoch = epoch;
  ReleaseSRWLockExclusive(&init_lock);
  WakeAllConditionVariable(&init_done);
}

void _Init_thread_abort(int *guard) {
  AcquireSRWLockExclusive(&init_lock);
  *guard = 0;
  ReleaseSRWLockExclusive(&init_lock);
  WakeAllConditionVariable(&init_done);
}

// MSVC-mangled operator new/delete and std::nothrow
const char msvc_nothrow __asm__("?nothrow@std@@3Unothrow_t@1@B") = 0;
void *msvc_new_nothrow(size_t n, const void *tag) __asm__("??2@YAPEAX_KAEBUnothrow_t@std@@@Z");
void *msvc_new_nothrow(size_t n, const void *tag) { (void)tag; return malloc(n ? n : 1); }
void *msvc_new_array(size_t n) __asm__("??_U@YAPEAX_K@Z");
void *msvc_new_array(size_t n) { void *p = malloc(n ? n : 1); if (!p) abort(); return p; }
void msvc_delete_sized(void *p, size_t n) __asm__("??3@YAXPEAX_K@Z");
void msvc_delete_sized(void *p, size_t n) { (void)n; free(p); }
void msvc_delete_array(void *p) __asm__("??_V@YAXPEAX@Z");
void msvc_delete_array(void *p) { free(p); }
