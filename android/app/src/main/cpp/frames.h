#pragma once
#include <cstdint>

namespace mt {

/**
 * Blank out (make transparent) the 8×8 blocks of [cur] that look like what is
 * already on screen, [shown], and copy the others into [shown].
 * Returns the share of blocks kept, or -1 when something on screen has to
 * become more transparent, which drawing on top can't do.
 */
float keepChanges(uint8_t* cur, uint8_t* shown, int w, int h, int tolerance);

}  // namespace mt
