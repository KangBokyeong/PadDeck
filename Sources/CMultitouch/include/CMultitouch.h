#pragma once
#include <stddef.h>
#include <stdint.h>

// Contact record delivered by the private MultitouchSupport framework.
// Declared in C so the layout is fixed by the C ABI and checked below.
typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint pos, vel; } MTVector;
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex, state, fingerID, handID;
    MTVector normalized;
    float size;
    int32_t unk1;
    float angle, major, minor;
    MTVector absolute;
    int32_t unk2, unk3;
    float density;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 96, "MTTouch stride");
_Static_assert(offsetof(MTTouch, state) == 20, "state offset");
_Static_assert(offsetof(MTTouch, normalized) == 32, "normalized offset");
_Static_assert(offsetof(MTTouch, size) == 48, "size offset");

typedef int (*MTFrameCallback)(void *device, MTTouch *touches, int count, double timestamp, int frame);
