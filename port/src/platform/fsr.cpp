#include "fsr.h"

namespace port {
namespace platform {

const char* const kFsrEasuFragment = R"(
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D u_tex;
uniform vec4 u_con0;
uniform vec2 u_texel;

float luma(vec3 c) { return c.b * 0.5 + (c.r * 0.5 + c.g); }

void setF(inout vec2 dir, inout float len, float w, float lA, float lB, float lC, float lD, float lE) {
    float dc = lD - lC;
    float cb = lC - lB;
    float lenX = max(abs(dc), abs(cb));
    lenX = lenX > 0.0 ? 1.0 / lenX : 0.0;
    float dirX = lD - lB;
    dir.x += dirX * w;
    lenX = clamp(abs(dirX) * lenX, 0.0, 1.0);
    lenX *= lenX;
    len += lenX * w;
    float ec = lE - lC;
    float ca = lC - lA;
    float lenY = max(abs(ec), abs(ca));
    lenY = lenY > 0.0 ? 1.0 / lenY : 0.0;
    float dirY = lE - lA;
    dir.y += dirY * w;
    lenY = clamp(abs(dirY) * lenY, 0.0, 1.0);
    lenY *= lenY;
    len += lenY * w;
}

void tapF(inout vec3 aC, inout float aW, vec2 off, vec2 dir, vec2 len2, float lob, float clp, vec3 c) {
    vec2 v = vec2(off.x * dir.x + off.y * dir.y, off.x * (-dir.y) + off.y * dir.x) * len2;
    float d2 = min(v.x * v.x + v.y * v.y, clp);
    float wB = 2.0 / 5.0 * d2 - 1.0;
    float wA = lob * d2 - 1.0;
    wB *= wB;
    wA *= wA;
    wB = 25.0 / 16.0 * wB - (25.0 / 16.0 - 1.0);
    float w = wB * wA;
    aC += c * w;
    aW += w;
}

vec3 at(vec2 fp, float x, float y) { return texture2D(u_tex, (fp + vec2(x, y) + 0.5) * u_texel).rgb; }

void main() {
    vec2 pp = floor(gl_FragCoord.xy) * u_con0.xy + u_con0.zw;
    vec2 fp = floor(pp);
    pp -= fp;
    vec3 b = at(fp, 0.0, -1.0), c = at(fp, 1.0, -1.0);
    vec3 e = at(fp, -1.0, 0.0), f = at(fp, 0.0, 0.0), g = at(fp, 1.0, 0.0), h = at(fp, 2.0, 0.0);
    vec3 i = at(fp, -1.0, 1.0), j = at(fp, 0.0, 1.0), k = at(fp, 1.0, 1.0), l = at(fp, 2.0, 1.0);
    vec3 n = at(fp, 0.0, 2.0), o = at(fp, 1.0, 2.0);
    float bL = luma(b), cL = luma(c), eL = luma(e), fL = luma(f), gL = luma(g), hL = luma(h);
    float iL = luma(i), jL = luma(j), kL = luma(k), lL = luma(l), nL = luma(n), oL = luma(o);

    vec2 dir = vec2(0.0);
    float len = 0.0;
    setF(dir, len, (1.0 - pp.x) * (1.0 - pp.y), bL, eL, fL, gL, jL);
    setF(dir, len, pp.x * (1.0 - pp.y), cL, fL, gL, hL, kL);
    setF(dir, len, (1.0 - pp.x) * pp.y, fL, iL, jL, kL, nL);
    setF(dir, len, pp.x * pp.y, gL, jL, kL, lL, oL);

    float dirR = dir.x * dir.x + dir.y * dir.y;
    bool zro = dirR < 1.0 / 32768.0;
    dirR = zro ? 1.0 : inversesqrt(dirR);
    dir.x = zro ? 1.0 : dir.x;
    dir *= dirR;
    len = len * 0.5;
    len *= len;
    float stretch = (dir.x * dir.x + dir.y * dir.y) / max(abs(dir.x), abs(dir.y));
    vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
    float lob = 0.5 + ((1.0 / 4.0 - 0.04) - 0.5) * len;
    float clp = 1.0 / lob;

    vec3 aC = vec3(0.0);
    float aW = 0.0;
    tapF(aC, aW, vec2(0.0, -1.0) - pp, dir, len2, lob, clp, b);
    tapF(aC, aW, vec2(1.0, -1.0) - pp, dir, len2, lob, clp, c);
    tapF(aC, aW, vec2(-1.0, 1.0) - pp, dir, len2, lob, clp, i);
    tapF(aC, aW, vec2(0.0, 1.0) - pp, dir, len2, lob, clp, j);
    tapF(aC, aW, vec2(0.0, 0.0) - pp, dir, len2, lob, clp, f);
    tapF(aC, aW, vec2(-1.0, 0.0) - pp, dir, len2, lob, clp, e);
    tapF(aC, aW, vec2(1.0, 1.0) - pp, dir, len2, lob, clp, k);
    tapF(aC, aW, vec2(2.0, 1.0) - pp, dir, len2, lob, clp, l);
    tapF(aC, aW, vec2(2.0, 0.0) - pp, dir, len2, lob, clp, h);
    tapF(aC, aW, vec2(1.0, 0.0) - pp, dir, len2, lob, clp, g);
    tapF(aC, aW, vec2(1.0, 2.0) - pp, dir, len2, lob, clp, o);
    tapF(aC, aW, vec2(0.0, 2.0) - pp, dir, len2, lob, clp, n);

    vec3 mn = min(min(f, g), min(j, k));
    vec3 mx = max(max(f, g), max(j, k));
    vec3 pix = aW != 0.0 ? aC / aW : f;
    gl_FragColor = vec4(min(mx, max(mn, pix)), 1.0);
}
)";

const char* const kFsrRcasFragment = R"(
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D u_tex;
uniform vec2 u_texel;
uniform float u_sharp;
varying vec2 v_uv;

void main() {
    vec3 b = texture2D(u_tex, v_uv + vec2(0.0, -u_texel.y)).rgb;
    vec3 d = texture2D(u_tex, v_uv + vec2(-u_texel.x, 0.0)).rgb;
    vec3 e = texture2D(u_tex, v_uv).rgb;
    vec3 f = texture2D(u_tex, v_uv + vec2(u_texel.x, 0.0)).rgb;
    vec3 h = texture2D(u_tex, v_uv + vec2(0.0, u_texel.y)).rgb;
    vec3 mn4 = min(min(b, d), min(f, h));
    vec3 mx4 = max(max(b, d), max(f, h));
    // В ffx_fsr1.h делители без защиты: на чисто чёрном и белом в GLSL получился бы NaN
    vec3 hitMin = min(mn4, e) / max(4.0 * mx4, vec3(1.0 / 65536.0));
    vec3 hitMax = (1.0 - max(mx4, e)) / min(4.0 * mn4 - 4.0, vec3(-1.0 / 65536.0));
    vec3 lobeRGB = max(-hitMin, hitMax);
    float lobe = max(-(0.25 - 1.0 / 16.0), min(max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b)), 0.0)) * u_sharp;
    vec3 pix = (lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0);
    gl_FragColor = vec4(pix, 1.0);
}
)";

const char* const kFsrTemporalFragment = R"(
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
varying vec2 v_uv;
uniform sampler2D u_tex;
uniform highp sampler2D u_depth;
uniform sampler2D u_history;
uniform vec4 u_proj;
uniform vec4 u_r0;
uniform vec4 u_r1;
uniform vec4 u_r2;
uniform vec2 u_texel;
uniform vec2 u_histTexel;
uniform float u_reset;

vec3 toYCoCg(vec3 c) {
    return vec3(0.25 * c.r + 0.5 * c.g + 0.25 * c.b, 0.5 * c.r - 0.5 * c.b,
                -0.25 * c.r + 0.5 * c.g - 0.25 * c.b);
}
vec3 toRGB(vec3 c) { return vec3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z); }

// Catmull-Rom по истории (пять билинейных выборок): при перепроецировании «в пиксель» билинейная
// выборка чуть мылит каждый кадр и мягкость копится — TAA в post.cpp берёт историю так же
vec3 histCatmull(vec2 uv) {
    vec2 p1 = floor(uv / u_histTexel - 0.5) + 0.5;
    vec2 f = uv / u_histTexel - p1;
    vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    vec2 w3 = f * f * (-0.5 + 0.5 * f);
    vec2 w12 = w1 + w2;
    vec2 t0 = (p1 - 1.0) * u_histTexel;
    vec2 t3 = (p1 + 2.0) * u_histTexel;
    vec2 t12 = (p1 + w2 / w12) * u_histTexel;
    float wa = w12.x * w0.y, wb = w0.x * w12.y, wc = w12.x * w12.y;
    float wd = w3.x * w12.y, we = w12.x * w3.y;
    vec3 sum = texture2D(u_history, vec2(t12.x, t0.y)).rgb * wa;
    sum += texture2D(u_history, vec2(t0.x, t12.y)).rgb * wb;
    sum += texture2D(u_history, t12).rgb * wc;
    sum += texture2D(u_history, vec2(t3.x, t12.y)).rgb * wd;
    sum += texture2D(u_history, vec2(t12.x, t3.y)).rgb * we;
    return sum / (wa + wb + wc + wd + we);
}

// Зажим истории — как у TAA в post.cpp: соседи 3×3 нынешнего кадра в YCoCg, среднее ± 1.25 разброса.
// В RGB тёмная линия на светлой крыше проходит зажим и оставляет двойную кромку на повороте камеры
void main() {
    vec3 c = texture2D(u_tex, v_uv).rgb;
    vec3 m1 = vec3(0.0), m2 = vec3(0.0);
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) {
            vec3 n = toYCoCg(texture2D(u_tex, v_uv + vec2(float(x), float(y)) * u_texel).rgb);
            m1 += n;
            m2 += n * n;
        }
    vec3 mean = m1 / 9.0;
    vec3 sigma = sqrt(max(m2 / 9.0 - mean * mean, 0.0));

    float d = texture2D(u_depth, v_uv).r * 2.0 - 1.0;
    float z = 2.0 * u_proj.z * u_proj.w / ((u_proj.w - u_proj.z) * d - (u_proj.w + u_proj.z));
    vec4 p = vec4((v_uv * 2.0 - 1.0) * u_proj.xy * -z, z, 1.0);
    vec3 q = vec3(dot(u_r0, p), dot(u_r1, p), dot(u_r2, p));
    vec2 prev = q.z < -1e-3 ? q.xy / (-q.z * u_proj.xy) * 0.5 + 0.5 : vec2(-1.0);
    float expected = -z / u_proj.w;
    if (u_reset > 0.5 || prev.x < 0.0 || prev.x > 1.0 || prev.y < 0.0 || prev.y > 1.0) {
        gl_FragColor = vec4(c, expected);
        return;
    }
    vec3 h = toRGB(clamp(toYCoCg(histCatmull(prev)), mean - 1.25 * sigma, mean + 1.25 * sigma));
    // В покое история держится ~6 кадров (джиттер набирает выборку), на ходу — треть: перепроецирование
    // не идеально, и шлейф был бы заметнее выигрыша в детали
    float fresh = mix(0.18, 0.6, clamp(length((v_uv - prev) / u_histTexel) / 6.0, 0.0, 1.0));
    if (abs(texture2D(u_history, prev).a - expected) > 0.1 * expected + 0.01) fresh = 1.0;
    gl_FragColor = vec4(mix(h, c, fresh), expected);
}
)";

}
}
