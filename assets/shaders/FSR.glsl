// LICENSE
// =======
// Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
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

// FidelityFX Super Resolution v1.0 (FSR) by AMD
// Pure Fragment Shader EASU + RCAS port for mpv legacy vo_gpu / OpenGL ES 3.0.
//
// Compatibility notes:
// - Hooks MAIN with HOOKED_tex / HOOKED_texOff so it works on both desktop ANGLE GLES 3.0
//   (no compute shaders / no SSBO) and Android MediaCodec zero-copy samplerExternalOES textures.
// - Avoids libplacebo-only PARAM directives, linearize()/delinearize() builtins, COMPUTE,
//   imageStore, and textureGather/texelFetch extensions.
// - EASU upscaling runs whenever output pixel area exceeds input MAIN area; RCAS sharpening runs
//   in both upscaled and 1:1 playback so FSR yields crisp, consistent edge enhancement on both
//   Windows and Android.

//!HOOK MAIN
//!BIND HOOKED
//!DESC FidelityFX Super Resolution v1.0 (EASU - vo_gpu GLES3 Fragment Shader)
//!WHEN OUTPUT.w OUTPUT.h * MAIN.w MAIN.h * >
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!COMPONENTS 4

// Fast perceptual luma weight (0.5*R + G + 0.5*B) matching AMD FSR1 EASU.
float fsrLuma(vec3 c) {
    return c.b * 0.5 + (c.r * 0.5 + c.g);
}

// Accumulate directional gradient and anisotropy feature length across a 2x2 neighborhood.
void fsrEasuSet(
    inout vec2 dir,
    inout float len,
    vec2 pp,
    bool biS, bool biT, bool biU, bool biV,
    float lA, float lB, float lC, float lD, float lE
) {
    float w = 0.0;
    if (biS) w = (1.0 - pp.x) * (1.0 - pp.y);
    if (biT) w = pp.x * (1.0 - pp.y);
    if (biU) w = (1.0 - pp.x) * pp.y;
    if (biV) w = pp.x * pp.y;

    float dc = lD - lC;
    float cb = lC - lB;
    float lenX = max(abs(dc), abs(cb));
    lenX = 1.0 / max(lenX, 1e-5);
    float dirX = lD - lB;
    dir.x += dirX * w;
    lenX = clamp(abs(dirX) * lenX, 0.0, 1.0);
    lenX *= lenX;
    len += lenX * w;

    float ec = lE - lC;
    float ca = lC - lA;
    float lenY = max(abs(ec), abs(ca));
    lenY = 1.0 / max(lenY, 1e-5);
    float dirY = lE - lA;
    dir.y += dirY * w;
    lenY = clamp(abs(dirY) * lenY, 0.0, 1.0);
    lenY *= lenY;
    len += lenY * w;
}

// Elliptical Lanczos2 approximation tap accumulation.
void fsrEasuTap(
    inout vec3 aC,
    inout float aW,
    vec2 off,
    vec2 dir,
    vec2 len,
    float lob,
    float clp,
    vec3 c
) {
    vec2 v;
    v.x = (off.x * dir.x) + (off.y * dir.y);
    v.y = (off.x * (-dir.y)) + (off.y * dir.x);
    v *= len;
    float d2 = min(dot(v, v), clp);

    // (25/16 * (2/5 * x^2 - 1)^2 - (25/16 - 1)) * (1/4 * x^2 - 1)^2
    float wB = 0.4 * d2 - 1.0;
    float wA = lob * d2 - 1.0;
    wB *= wB;
    wA *= wA;
    wB = 1.5625 * wB - 0.5625;
    float w = wB * wA;

    aC += c * w;
    aW += w;
}

vec4 hook() {
    // Subpixel position in input texel space centered on texel centers.
    vec2 pp = HOOKED_pos * HOOKED_size - vec2(0.5);
    vec2 fp = floor(pp);
    pp -= fp;

    // 12-tap cross layout around top-left center texel `f` at (0, 0):
    //     b c
    //   e f g h
    //   i j k l
    //     n o
    vec2 base = (fp + vec2(0.5)) * HOOKED_pt;
    vec2 pt = HOOKED_pt;

    vec3 b = HOOKED_tex(base + vec2( 0.0, -1.0) * pt).rgb;
    vec3 c = HOOKED_tex(base + vec2( 1.0, -1.0) * pt).rgb;
    vec3 e = HOOKED_tex(base + vec2(-1.0,  0.0) * pt).rgb;
    vec4 f4 = HOOKED_tex(base);
    vec3 f = f4.rgb;
    vec3 g = HOOKED_tex(base + vec2( 1.0,  0.0) * pt).rgb;
    vec3 h = HOOKED_tex(base + vec2( 2.0,  0.0) * pt).rgb;
    vec3 i = HOOKED_tex(base + vec2(-1.0,  1.0) * pt).rgb;
    vec3 j = HOOKED_tex(base + vec2( 0.0,  1.0) * pt).rgb;
    vec3 k = HOOKED_tex(base + vec2( 1.0,  1.0) * pt).rgb;
    vec3 l = HOOKED_tex(base + vec2( 2.0,  1.0) * pt).rgb;
    vec3 n = HOOKED_tex(base + vec2( 0.0,  2.0) * pt).rgb;
    vec3 o = HOOKED_tex(base + vec2( 1.0,  2.0) * pt).rgb;

    float bL = fsrLuma(b);
    float cL = fsrLuma(c);
    float eL = fsrLuma(e);
    float fL = fsrLuma(f);
    float gL = fsrLuma(g);
    float hL = fsrLuma(h);
    float iL = fsrLuma(i);
    float jL = fsrLuma(j);
    float kL = fsrLuma(k);
    float lL = fsrLuma(l);
    float nL = fsrLuma(n);
    float oL = fsrLuma(o);

    // Accumulate gradient direction and anisotropy across the 4 center texels.
    vec2 dir = vec2(0.0);
    float len = 0.0;
    fsrEasuSet(dir, len, pp, true,  false, false, false, bL, eL, fL, gL, jL);
    fsrEasuSet(dir, len, pp, false, true,  false, false, cL, fL, gL, hL, kL);
    fsrEasuSet(dir, len, pp, false, false, true,  false, fL, iL, jL, kL, nL);
    fsrEasuSet(dir, len, pp, false, false, false, true,  gL, jL, kL, lL, oL);

    // Normalize edge direction with safe fallback on flat regions.
    float dirR = dot(dir, dir);
    bool zro = dirR < (1.0 / 32768.0);
    dirR = 1.0 / sqrt(max(dirR, 1.0 / 32768.0));
    dir = zro ? vec2(1.0, 0.0) : (dir * dirR);

    // Convert accumulated feature strength into elliptical stretch & negative-lobe sharpness.
    len = len * 0.5;
    len *= len;
    float stretch = (dir.x * dir.x + dir.y * dir.y) / max(abs(dir.x), abs(dir.y));
    vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
    float lob = 0.5 + ((1.0 / 4.0 - 0.04) - 0.5) * len;
    float clp = 1.0 / lob;

    // Anti-ringing bounds from the 4 nearest center texels.
    vec3 min4 = min(min(f, g), min(j, k));
    vec3 max4 = max(max(f, g), max(j, k));

    // Accumulate all 12 weighted directional Lanczos2 taps.
    vec3 aC = vec3(0.0);
    float aW = 0.0;
    fsrEasuTap(aC, aW, vec2( 0.0, -1.0) - pp, dir, len2, lob, clp, b);
    fsrEasuTap(aC, aW, vec2( 1.0, -1.0) - pp, dir, len2, lob, clp, c);
    fsrEasuTap(aC, aW, vec2(-1.0,  0.0) - pp, dir, len2, lob, clp, e);
    fsrEasuTap(aC, aW, vec2( 0.0,  0.0) - pp, dir, len2, lob, clp, f);
    fsrEasuTap(aC, aW, vec2( 1.0,  0.0) - pp, dir, len2, lob, clp, g);
    fsrEasuTap(aC, aW, vec2( 2.0,  0.0) - pp, dir, len2, lob, clp, h);
    fsrEasuTap(aC, aW, vec2(-1.0,  1.0) - pp, dir, len2, lob, clp, i);
    fsrEasuTap(aC, aW, vec2( 0.0,  1.0) - pp, dir, len2, lob, clp, j);
    fsrEasuTap(aC, aW, vec2( 1.0,  1.0) - pp, dir, len2, lob, clp, k);
    fsrEasuTap(aC, aW, vec2( 2.0,  1.0) - pp, dir, len2, lob, clp, l);
    fsrEasuTap(aC, aW, vec2( 0.0,  2.0) - pp, dir, len2, lob, clp, n);
    fsrEasuTap(aC, aW, vec2( 1.0,  2.0) - pp, dir, len2, lob, clp, o);

    vec3 pix = clamp(aC / max(aW, 1e-5), min4, max4);
    return vec4(pix, f4.a);
}

//!HOOK MAIN
//!BIND HOOKED
//!DESC FidelityFX Super Resolution v1.0 (RCAS - vo_gpu GLES3 Fragment Shader)

// RCAS sharpening in stops (0.0 = sharpest, 2.0 = softest, AMD default 0.2).
#define SHARPNESS 0.2
#define FSR_RCAS_LIMIT (0.25 - (1.0 / 16.0))

float rcasLuma(vec3 c) {
    return c.b * 0.5 + (c.r * 0.5 + c.g);
}

vec4 hook() {
    // 5-tap cross neighborhood:
    //   b
    // d e f
    //   h
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 b = clamp(HOOKED_texOff(vec2( 0.0, -1.0)).rgb, 0.0, 1.0);
    vec3 d = clamp(HOOKED_texOff(vec2(-1.0,  0.0)).rgb, 0.0, 1.0);
    vec3 e = clamp(center.rgb, 0.0, 1.0);
    vec3 f = clamp(HOOKED_texOff(vec2( 1.0,  0.0)).rgb, 0.0, 1.0);
    vec3 h = clamp(HOOKED_texOff(vec2( 0.0,  1.0)).rgb, 0.0, 1.0);

    float bL = rcasLuma(b);
    float dL = rcasLuma(d);
    float eL = rcasLuma(e);
    float fL = rcasLuma(f);
    float hL = rcasLuma(h);

    // Local noise detection (attenuates sharpening on noisy/grainy impulses).
    float nz = 0.25 * (bL + dL + fL + hL) - eL;
    float maxL = max(max(max(bL, dL), eL), max(fL, hL));
    float minL = min(min(min(bL, dL), eL), min(fL, hL));
    nz = clamp(abs(nz) / max(maxL - minL, 1e-5), 0.0, 1.0);
    nz = -0.5 * nz + 1.0;

    // Min and max of ring & full 5-tap neighborhood.
    vec3 mn4 = min(min(b, d), min(f, h));
    vec3 mx4 = max(max(b, d), max(f, h));
    vec3 mn5 = min(mn4, e);
    vec3 mx5 = max(mx4, e);

    // Exact AMD RCAS per-channel [0, 1] clipping limit.
    vec3 hitMin = mn5 / max(4.0 * mx4, vec3(1e-5));
    vec3 hitMax = (1.0 - mx5) / max(4.0 * (1.0 - mn4), vec3(1e-5));
    vec3 lobeRGB = max(-hitMin, -hitMax);
    float lobe = max(-FSR_RCAS_LIMIT, min(max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b)), 0.0)) * exp2(-SHARPNESS);
    lobe *= nz;

    float rcpL = 1.0 / (4.0 * lobe + 1.0);
    vec3 pix = clamp((lobe * (b + d + h + f) + e) * rcpL, 0.0, 1.0);
    return vec4(pix, center.a);
}
