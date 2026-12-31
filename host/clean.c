// Blood has no cache instructions. This writes the cache line at `at` back to
// memory, for a guest that reads it uncached. x86 caches do that by themselves.
void host_clean(unsigned long at) {
#ifdef __aarch64__
  __asm__ volatile("dsb ishst; dc cvac, %0; dsb sy" : : "r"(at) : "memory");
#else
  (void)at;
#endif
}

// Blood has no variable that a signal handler could look into.
static int kept;
void host_keep(int value) { __atomic_store_n(&kept, value, __ATOMIC_RELEASE); }
int host_kept(void) { return __atomic_load_n(&kept, __ATOMIC_ACQUIRE); }

// The thread that asked to be known as the main one. The C library knows a
// thread's id without a system call, which a filter could forbid the handler.
// Only Linux handles signals.
#ifdef __linux__
int gettid(void);
static int main_thread;
void host_this_is_main(void) { main_thread = gettid(); }
_Bool host_on_main_thread(void) { return gettid() == main_thread; }
#else
void host_this_is_main(void) {}
_Bool host_on_main_thread(void) { return 1; }
#endif
