// bc7enc's encoder and bc7decomp's decoder behind a C interface: both are C++ with no `extern "C"`,
// and the encoder's parameters a struct with methods, so nothing of theirs crosses to Zig (`bc7.zig`).

#include <stdbool.h>
#include <stdint.h>

#include "bc7decomp.h"
#include "bc7enc.h"

extern "C" {

// The encoder's tables, built once; idempotent, and to be called before any block is compressed.
void egg9_bc7_init(void) { bc7enc_compress_block_init(); }

// Sixteen texels, RGBA8 in rows top first, into one 16-byte block. `perceptual` weighs the error as
// luma and chroma, for color; otherwise each channel alike, for data. `uber_level` is the encoder's
// 0 (fastest) to 4 (best).
void egg9_bc7_compress(uint8_t *block, const uint8_t *texels, uint32_t uber_level, bool perceptual) {
    bc7enc_compress_block_params params;
    bc7enc_compress_block_params_init(&params);
    if (!perceptual) bc7enc_compress_block_params_init_linear_weights(&params);
    params.m_uber_level = uber_level;
    bc7enc_compress_block(block, texels, &params);
}

// One block back into its sixteen texels; false for a block no mode describes.
bool egg9_bc7_decode(const uint8_t *block, uint8_t *texels) {
    return bc7decomp::unpack_bc7(block, reinterpret_cast<bc7decomp::color_rgba *>(texels));
}
}
