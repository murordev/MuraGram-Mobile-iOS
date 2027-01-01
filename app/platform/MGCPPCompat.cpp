#include <stddef.h>
#include <stdlib.h>
#include <new>
#include <exception>

void* operator new(size_t size) {
    if (size == 0) size = 1;
    void *p = malloc(size);
    if (!p) {
        std::terminate();
    }
    return p;
}

void* operator new[](size_t size) {
    return ::operator new(size);
}

void operator delete(void *ptr) noexcept {
    if (ptr) free(ptr);
}

void operator delete[](void *ptr) noexcept {
    if (ptr) free(ptr);
}

void operator delete(void *ptr, size_t size) noexcept {
    (void)size;
    if (ptr) free(ptr);
}

void operator delete[](void *ptr, size_t size) noexcept {
    (void)size;
    if (ptr) free(ptr);
}
