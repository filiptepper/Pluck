#ifndef PluckAtomics_h
#define PluckAtomics_h

#include <stdatomic.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>

typedef struct {
    _Atomic int64_t value;
} PluckAtomicInt64;

typedef struct {
    _Atomic uint32_t value;
} PluckAtomicUInt32;

static inline void pluck_atomic_i64_init(PluckAtomicInt64 *a, int64_t v) {
    atomic_init(&a->value, v);
}

static inline int64_t pluck_atomic_i64_load_relaxed(const PluckAtomicInt64 *a) {
    return atomic_load_explicit(&a->value, memory_order_relaxed);
}

static inline int64_t pluck_atomic_i64_load_acquire(const PluckAtomicInt64 *a) {
    return atomic_load_explicit(&a->value, memory_order_acquire);
}

static inline void pluck_atomic_i64_store_release(PluckAtomicInt64 *a, int64_t v) {
    atomic_store_explicit(&a->value, v, memory_order_release);
}

static inline void pluck_atomic_u32_init(PluckAtomicUInt32 *a, uint32_t v) {
    atomic_init(&a->value, v);
}

static inline uint32_t pluck_atomic_u32_load_relaxed(const PluckAtomicUInt32 *a) {
    return atomic_load_explicit(&a->value, memory_order_relaxed);
}

static inline void pluck_atomic_u32_store_relaxed(PluckAtomicUInt32 *a, uint32_t v) {
    atomic_store_explicit(&a->value, v, memory_order_relaxed);
}

static inline uint32_t pluck_atomic_u32_exchange_relaxed(PluckAtomicUInt32 *a, uint32_t v) {
    return atomic_exchange_explicit(&a->value, v, memory_order_relaxed);
}

static inline uint32_t pluck_atomic_u32_fetch_add_relaxed(PluckAtomicUInt32 *a, uint32_t delta) {
    return atomic_fetch_add_explicit(&a->value, delta, memory_order_relaxed);
}

static inline void pluck_atomic_u32_max_float_bits(PluckAtomicUInt32 *a, float candidate) {
    if (!isfinite(candidate)) { return; }
    uint32_t candidateBits = 0;
    memcpy(&candidateBits, &candidate, sizeof(uint32_t));
    uint32_t currentBits = atomic_load_explicit(&a->value, memory_order_relaxed);
    for (;;) {
        float current = 0.0f;
        memcpy(&current, &currentBits, sizeof(float));
        if (candidate <= current) { return; }
        if (atomic_compare_exchange_weak_explicit(
                &a->value, &currentBits, candidateBits,
                memory_order_relaxed, memory_order_relaxed)) {
            return;
        }
    }
}

#endif /* PluckAtomics_h */
