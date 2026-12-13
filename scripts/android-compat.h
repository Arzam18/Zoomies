#ifndef ZOOMIES_ANDROID_COMPAT_H
#define ZOOMIES_ANDROID_COMPAT_H

/*
 * Snail's POSIX runtime uses aligned_alloc(3). Bionic only exposes
 * aligned_alloc from Android API 28, while this engine targets API 24.
 * posix_memalign is available from API 17 and has equivalent alignment
 * behaviour for the 64-byte allocations used by Snail's allocator.
 */
#include <stddef.h>
#include <stdlib.h>
#include <sys/mman.h>

static inline void *zoomies_android_aligned_alloc(size_t alignment, size_t size)
{
    void *pointer = NULL;
    if (posix_memalign(&pointer, alignment, size) != 0)
        return NULL;
    return pointer;
}

#define aligned_alloc zoomies_android_aligned_alloc

/* Linux UAPI value. Older Android NDK headers may omit the advice macro. */
#ifndef MADV_HUGEPAGE
#define MADV_HUGEPAGE 14
#endif

#endif /* ZOOMIES_ANDROID_COMPAT_H */
