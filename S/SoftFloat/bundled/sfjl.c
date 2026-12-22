#include <stdint.h>
#include "platform.h"
#include "softfloat.h"

// softfloat_roundingMode and softfloat_exceptionFlags are _Thread_local. A
// foreign caller cannot reach them through their symbol on every platform
// (macOS TLV descriptors, MinGW emutls, or a cached address on ELF), so the
// state is set and read through these functions, on the calling thread.

void sfjl_begin( uint8_t mode )
{
    softfloat_roundingMode = mode;
    softfloat_exceptionFlags = 0;
}

uint8_t sfjl_flags( void )
{
    return softfloat_exceptionFlags;
}
