// LICENSE
// =======
// Copyright (c) 2017-2019 Advanced Micro Devices, Inc. All rights reserved.
// -------
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
// -------
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
// Software.
// -------
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
// WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR
// COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
// ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

// FidelityFX Contrast Adaptive Sharpening (CAS) by AMD
// Legacy vo_gpu / OpenGL ES 3.0 compatible Fragment Shader port for mpv (libmpv & Android vo=gpu).
//
// Compatibility notes:
// - Hooks MAIN with HOOKED_texOff so it works on both desktop ANGLE GLES 3.0 and Android
//   MediaCodec zero-copy samplerExternalOES textures (which expose MAIN without a separate LUMA plane).
// - Avoids libplacebo-only PARAM directives, linearize()/delinearize() builtins, and GLES 3.1+
//   compute/textureGather extensions.
// - Runs at both 1:1 native resolution and scaled output resolutions (no upscale-only WHEN gate).

//!HOOK MAIN
//!BIND HOOKED
//!DESC FidelityFX Contrast Adaptive Sharpening (CAS) - vo_gpu GLES3 Fragment Shader

// User tuning parameter in [0.0, 1.0]. Moderate-crisp default without ringing or color shift.
#define SHARPNESS 0.55

vec4 hook() {
    // 3x3 neighborhood around center pixel `e`:
    // a b c
    // d e f
    // g h i
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 a = max(HOOKED_texOff(vec2(-1.0, -1.0)).rgb, vec3(0.0));
    vec3 b = max(HOOKED_texOff(vec2( 0.0, -1.0)).rgb, vec3(0.0));
    vec3 c = max(HOOKED_texOff(vec2( 1.0, -1.0)).rgb, vec3(0.0));
    vec3 d = max(HOOKED_texOff(vec2(-1.0,  0.0)).rgb, vec3(0.0));
    vec3 e = max(center.rgb, vec3(0.0));
    vec3 f = max(HOOKED_texOff(vec2( 1.0,  0.0)).rgb, vec3(0.0));
    vec3 g = max(HOOKED_texOff(vec2(-1.0,  1.0)).rgb, vec3(0.0));
    vec3 h = max(HOOKED_texOff(vec2( 0.0,  1.0)).rgb, vec3(0.0));
    vec3 i = max(HOOKED_texOff(vec2( 1.0,  1.0)).rgb, vec3(0.0));

    // Fast approximate gamma 2.0 linearization per AMD FidelityFX CAS guidelines.
    a *= a;
    b *= b;
    c *= c;
    d *= d;
    e *= e;
    f *= f;
    g *= g;
    h *= h;
    i *= i;

    // Soft min and max across cross (d, e, f, b, h) and diagonals (a, c, g, i).
    vec3 mnRGB = min(min(min(d, e), min(f, b)), h);
    vec3 mnRGB2 = min(mnRGB, min(min(a, c), min(g, i)));
    mnRGB += mnRGB2;

    vec3 mxRGB = max(max(max(d, e), max(f, b)), h);
    vec3 mxRGB2 = max(mxRGB, max(max(a, c), max(g, i)));
    mxRGB += mxRGB2;

    // Smooth minimum distance to signal limit divided by smooth max.
    vec3 rcpMRGB = 1.0 / max(mxRGB, vec3(1e-5));
    vec3 ampRGB = clamp(min(mnRGB, 2.0 - mxRGB) * rcpMRGB, 0.0, 1.0);
    ampRGB = sqrt(ampRGB);

    // Filter weight shaping: higher SHARPNESS raises negative lobe peak up to -1/5.
    float peak = -1.0 / mix(8.0, 5.0, clamp(SHARPNESS, 0.0, 1.0));
    vec3 wRGB = ampRGB * peak;
    vec3 rcpWeightRGB = 1.0 / (1.0 + 4.0 * wRGB);

    // 5-tap cross filter:
    //   0 w 0
    //   w 1 w
    //   0 w 0
    vec3 window = (b + d) + (f + h);
    vec3 outColor = clamp((window * wRGB + e) * rcpWeightRGB, 0.0, 1.0);

    // Return to perceptual gamma ~2.0 space preserving original alpha.
    return vec4(sqrt(outColor), center.a);
}
