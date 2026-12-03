// The few Win32 calls the shared runtime makes, on POSIX (macOS, Linux), with the
// same names and meaning, so runtime.jai, pacing.jai, debug.jai, states.jai
// and display.jai keep one body for both systems: events (auto- and
// manual-reset), counting semaphores, threads (a thread's handle is
// signalled when it ends), WaitForSingleObject with a timeout in
// milliseconds, the performance counter, and FILETIME times.
//
// Only what those files use. Handles are never closed (the runtime makes a
// handful, once).

HANDLE        :: *void;
HMODULE       :: *void;
INFINITE      :: 0xFFFF_FFFF;
WAIT_OBJECT_0 :: 0;
WAIT_TIMEOUT  :: 0x102;

CreateEventW :: (attributes: *void, manual_reset: s32, initial: s32, name: *u16) -> HANDLE {
    o := new_object(.EVENT);
    o.manual_reset = manual_reset != 0;
    o.count = cast(s32) ifx initial then 1 else 0;
    return o;
}

SetEvent :: (event: HANDLE) -> s32 {
    o := cast(*Win_Object) event;
    pthread_mutex_lock(*o.mutex);
    o.count = 1;
    pthread_cond_broadcast(*o.cond);
    pthread_mutex_unlock(*o.mutex);
    return 1;
}

// SetEvent for callbacks on threads with no Jai context (CVDisplayLink's).
SetEvent_c :: (event: HANDLE) #c_call {
    o := cast(*Win_Object) event;
    pthread_mutex_lock(*o.mutex);
    o.count = 1;
    pthread_cond_broadcast(*o.cond);
    pthread_mutex_unlock(*o.mutex);
}

ResetEvent :: (event: HANDLE) -> s32 {
    o := cast(*Win_Object) event;
    pthread_mutex_lock(*o.mutex);
    o.count = 0;
    pthread_mutex_unlock(*o.mutex);
    return 1;
}

CreateSemaphoreW :: (attributes: *void, initial: s32, maximum: s32, name: *u16) -> HANDLE {
    o := new_object(.SEMAPHORE);
    o.count = initial;
    o.maximum = maximum;
    return o;
}

// Fails (0) when the count would pass the maximum, as Windows does.
ReleaseSemaphore :: (semaphore: HANDLE, count: s32, previous: *s32) -> s32 {
    o := cast(*Win_Object) semaphore;
    pthread_mutex_lock(*o.mutex);
    defer pthread_mutex_unlock(*o.mutex);
    if previous  previous.* = o.count;
    if o.count + count > o.maximum  return 0;
    o.count += count;
    pthread_cond_broadcast(*o.cond);
    return 1;
}

// `start` is a (param: *void) -> u32 #c_call procedure. A stack size of 0
// gets 8 MB (POSIX threads' default is 512 KB; Windows' is 1 MB, and
// Jai code is stack-hungry in debug builds).
CreateThread :: (attributes: *void, stack_size: u64, start: *void, param: *void, flags: u32, id: *u32) -> HANDLE {
    o := new_object(.THREAD);
    o.start = cast(Thread_Start) start;
    o.param = param;
    attr: pthread_attr_t;
    pthread_attr_init(*attr);
    defer pthread_attr_destroy(*attr);
    size := ifx stack_size then stack_size else 8 * 1024 * 1024;
    size = (size + 16383) & ~cast(u64) 16383;   // a multiple of the page size
    pthread_attr_setstacksize(*attr, size);
    // The game's threads keep the console's time: the performance cores
    // (macOS schedules a thread by its QoS class; the default may run it on
    // the efficiency cores). Linux has no such class for an ordinary
    // process; its scheduler moves busy threads to the fast cores itself.
    #if OS == .MACOS  pthread_attr_set_qos_class_np(*attr, QOS_CLASS_USER_INTERACTIVE, 0);
    trampoline :: (param: *void) -> *void #c_call {
        o := cast(*Win_Object) param;
        pthread_setspecific(thread_key, o);
        o.start(o.param);
        thread_ended(o);
        return null;
    }
    if pthread_create(*o.thread, *attr, trampoline, o) != 0  return null;
    return o;
}

// The calling thread ends now; its handle is signalled.
ExitThread :: (code: u32) {
    o := cast(*Win_Object) pthread_getspecific(thread_key);
    if o  thread_ended(o);
    pthread_exit(null);
}

#if OS == .MACOS {
// A thread's Mach port (the stall report reads its registers).
thread_mach_port :: (thread: HANDLE) -> u32 {
    o := cast(*Win_Object) thread;
    if !o || o.kind != .THREAD  return 0;
    return pthread_mach_thread_np(o.thread);
}
} else {
// A thread's pthread (the stall report signals it to read its registers).
thread_pthread :: (thread: HANDLE) -> pthread_t, ok: bool {
    o := cast(*Win_Object) thread;
    if !o || o.kind != .THREAD  return 0, false;
    return o.thread, true;
}
}

ExitProcess :: (code: u32) { _exit(cast(s32) code); }

SetThreadPriority :: (thread: HANDLE, priority: s32) -> s32 { return 1; }

// WAIT_OBJECT_0 when the object is signalled (taking an auto-reset event's
// signal or one of a semaphore's counts), WAIT_TIMEOUT after `ms`.
WaitForSingleObject :: (handle: HANDLE, ms: u32) -> u32 {
    o := cast(*Win_Object) handle;
    pthread_mutex_lock(*o.mutex);
    defer pthread_mutex_unlock(*o.mutex);
    if ms != INFINITE {
        // The condition variables count against the monotonic clock on
        // Linux (new_object), so setting the time of day doesn't stretch
        // or cut a wait; macOS's timed wait has only the real-time clock.
        deadline: timespec;
        #if OS == .LINUX  clock_gettime(.MONOTONIC, *deadline);
        else              clock_gettime(.REALTIME, *deadline);
        deadline.tv_sec  += ms / 1000;
        deadline.tv_nsec += cast(s64) (ms % 1000) * 1_000_000;
        if deadline.tv_nsec >= 1_000_000_000 { deadline.tv_sec += 1; deadline.tv_nsec -= 1_000_000_000; }
        while o.count <= 0 {
            if pthread_cond_timedwait(*o.cond, *o.mutex, *deadline) != 0 && o.count <= 0  return WAIT_TIMEOUT;
        }
    } else {
        while o.count <= 0  pthread_cond_wait(*o.cond, *o.mutex);
    }
    if o.kind == .SEMAPHORE || (o.kind == .EVENT && !o.manual_reset)  o.count -= 1;
    return WAIT_OBJECT_0;
}

// The performance counter, in nanoseconds of the uptime clock (the clock
// mach_absolute_time counts; on Linux the monotonic clock, which doesn't
// count suspend either).
QueryPerformanceCounter :: (count: *s64) -> s32 {
    #if OS == .MACOS {
        count.* = cast(s64) clock_gettime_nsec_np(.UPTIME_RAW);
    } else {
        now: timespec;
        clock_gettime(.MONOTONIC, *now);
        count.* = now.tv_sec * 1_000_000_000 + now.tv_nsec;
    }
    return 1;
}
QueryPerformanceFrequency :: (frequency: *s64) -> s32 {
    frequency.* = 1_000_000_000;
    return 1;
}

// FILETIME: 100 ns units since 1601-01-01 UTC.
FILETIME_UNIX_EPOCH :: 116_444_736_000_000_000;

GetSystemTimeAsFileTime :: (filetime: *u64) {
    now: timespec;
    clock_gettime(.REALTIME, *now);
    filetime.* = cast(u64) (FILETIME_UNIX_EPOCH + now.tv_sec * 10_000_000 + now.tv_nsec / 100);
}

// A FILETIME as local calendar time (both of Windows' steps at once).
filetime_to_local :: (filetime: u64) -> ok: bool, year: s64, month: s64, day: s64, hour: s64, minute: s64 {
    if filetime < FILETIME_UNIX_EPOCH  return false, 0, 0, 0, 0, 0;
    seconds := cast(time_t) ((filetime - FILETIME_UNIX_EPOCH) / 10_000_000);
    t: tm;
    if !localtime_r(*seconds, *t)  return false, 0, 0, 0, 0, 0;
    return true, t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min;
}

#scope_file

#if OS == .MACOS {
libsystem_w32 :: #library,system "libSystem";
pthread_attr_set_qos_class_np :: (attr: *pthread_attr_t, qos: u32, relative_priority: s32) -> s32 #foreign libsystem_w32;
QOS_CLASS_USER_INTERACTIVE :: 0x21;
}

Thread_Start :: #type (param: *void) -> u32 #c_call;

Win_Object :: struct {
    kind:   enum u8 { EVENT; SEMAPHORE; THREAD; };
    mutex:  pthread_mutex_t;
    cond:   pthread_cond_t;
    count:  s32;            // event: 1 signalled; semaphore: its count; thread: 1 once it ended
    maximum: s32;
    manual_reset: bool;     // events; a thread's "event" stays signalled
    thread: pthread_t;
    start:  Thread_Start;
    param:  *void;
}

thread_key: pthread_key_t;
thread_key_made: bool;

new_object :: (kind: type_of(Win_Object.kind)) -> *Win_Object {
    if !thread_key_made { pthread_key_create(*thread_key, null); thread_key_made = true; }
    o := New(Win_Object);
    o.kind = kind;
    o.manual_reset = kind == .THREAD;
    pthread_mutex_init(*o.mutex, null);
    #if OS == .LINUX {
        attr: pthread_condattr_t;
        pthread_condattr_init(*attr);
        pthread_condattr_setclock(*attr, xx clockid_t.MONOTONIC);
        pthread_cond_init(*o.cond, *attr);
        pthread_condattr_destroy(*attr);
    } else {
        pthread_cond_init(*o.cond, null);
    }
    return o;
}

thread_ended :: (o: *Win_Object) #c_call {
    pthread_mutex_lock(*o.mutex);
    o.count = 1;
    pthread_cond_broadcast(*o.cond);
    pthread_mutex_unlock(*o.mutex);
}
