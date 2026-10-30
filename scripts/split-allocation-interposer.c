// Linux/glibc-only research instrumentation. Delegate directly to glibc to
// avoid dlsym/malloc recursion. Count calls on the synchronous execution thread.
// This is not an allocation replacement for production or a process-peak meter.
#include <errno.h>
#include <stddef.h>
#include <stdint.h>

extern void *__libc_malloc(size_t);
extern void *__libc_calloc(size_t, size_t);
extern void *__libc_realloc(void *, size_t);
extern void *__libc_memalign(size_t, size_t);

static _Thread_local int audit_enabled;
static _Thread_local uint64_t allocation_events;

void gangline_audit_begin(void) {
    allocation_events = 0;
    audit_enabled = 1;
}

uint64_t gangline_audit_end(void) {
    audit_enabled = 0;
    return allocation_events;
}

void *malloc(size_t size) {
    if (audit_enabled) ++allocation_events;
    return __libc_malloc(size);
}

void *calloc(size_t count, size_t size) {
    if (audit_enabled) ++allocation_events;
    return __libc_calloc(count, size);
}

void *realloc(void *pointer, size_t size) {
    if (audit_enabled) ++allocation_events;
    return __libc_realloc(pointer, size);
}

void *memalign(size_t alignment, size_t size) {
    if (audit_enabled) ++allocation_events;
    return __libc_memalign(alignment, size);
}

void *aligned_alloc(size_t alignment, size_t size) {
    if (audit_enabled) ++allocation_events;
    return __libc_memalign(alignment, size);
}

int posix_memalign(void **result, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || alignment % sizeof(void *) != 0 ||
        (alignment & (alignment - 1)) != 0) return EINVAL;
    if (audit_enabled) ++allocation_events;
    void *pointer = __libc_memalign(alignment, size);
    if (!pointer) return ENOMEM;
    *result = pointer;
    return 0;
}
