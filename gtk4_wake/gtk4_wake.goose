// Thread-safe wakeup companion package for gtk4 (no main_thread_only).
namespace gtk4_wake;

extern fn signal(token: u64) = "gs_gtk4_wake_signal";
