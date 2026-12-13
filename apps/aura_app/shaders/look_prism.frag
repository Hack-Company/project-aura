#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

// Shared by the four Prisma looks. The whole home backdrop is drawn here:
// uCore is the center of Aura's core in pixels and the pixels per unit.
uniform vec2 uSize;
uniform float uTime;
uniform float uHue;    // hue turn, 0-1 (0 = the look's own colors)
uniform float uEnergy; // 0 at rest, 1 when Aura listens or speaks
uniform vec3 uCore;    // x, y, scale

out vec4 fragColor;

#define PI 3.14159265

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float h3(vec3 p) { return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }

float noise(vec3 x) {
  vec3 i = floor(x);
  vec3 f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(mix(h3(i), h3(i + vec3(1, 0, 0)), f.x),
        mix(h3(i + vec3(0, 1, 0)), h3(i + vec3(1, 1, 0)), f.x), f.y),
    mix(mix(h3(i + vec3(0, 0, 1)), h3(i + vec3(1, 0, 1)), f.x),
        mix(h3(i + vec3(0, 1, 1)), h3(i + vec3(1, 1, 1)), f.x), f.y),
    f.z);
}

float fbm(vec3 p) {
  float a = 0.5, s = 0.0;
  for (int i = 0; i < 5; i++) {
    s += a * noise(p);
    p = p * 2.03 + vec3(1.7, 9.2, 3.1);
    a *= 0.5;
  }
  return s;
}

vec3 hueRot(vec3 c, float a) {
  const vec3 k = vec3(0.57735);
  float ca = cos(a);
  return c * ca + cross(k, c) * sin(a) + k * dot(k, c) * (1.0 - ca);
}

// Hue turn, filmic tone map, vignette and a touch of grain against banding.
vec4 finish(vec3 col, vec2 frag) {
  col = max(hueRot(col, uHue * 2.0 * PI), 0.0);
  col = (col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14);
  vec2 v = (frag - 0.5 * uSize) / uSize.y;
  col *= 1.0 - 0.35 * dot(v, v);
  col = pow(clamp(col, 0.0, 1.0), vec3(1.0 / 1.1));
  col += (hash(frag) - 0.5) / 255.0 * 2.0;
  return vec4(col, 1.0);
}

// Scene coordinates: units around the core, y up.
vec2 sceneUv(vec2 frag) {
  return vec2(frag.x - uCore.x, uCore.y - frag.y) / uCore.z;
}
// Prisma look: a cut glass crystal that splits light into a spectrum.

mat3 rotY(float a) { float c = cos(a), s = sin(a); return mat3(c, 0., -s, 0., 1., 0., s, 0., c); }
mat3 rotX(float a) { float c = cos(a), s = sin(a); return mat3(1., 0., 0., 0., c, s, 0., -s, c); }
mat3 rotZ(float a) { float c = cos(a), s = sin(a); return mat3(c, s, 0., -s, c, 0., 0., 0., 1.); }

float sdOct(vec3 p, float s) {
  p = abs(p);
  float m = p.x + p.y + p.z - s;
  vec3 q;
  if (3.0 * p.x < m) q = p.xyz;
  else if (3.0 * p.y < m) q = p.yzx;
  else if (3.0 * p.z < m) q = p.zxy;
  else return m * 0.57735027;
  float k = clamp(0.5 * (q.z - q.y + s), 0.0, s);
  return length(vec3(q.x, q.y - s + k, q.z - k));
}

// Object space: a tall octahedron with softly beveled edges.
float map(vec3 p) {
  p.y *= 0.78;
  return sdOct(p, 1.0) * 0.78 - 0.035;
}

vec3 nrm(vec3 p) {
  vec2 e = vec2(0.0015, 0.0);
  return normalize(vec3(map(p + e.xyy) - map(p - e.xyy),
                        map(p + e.yxy) - map(p - e.yxy),
                        map(p + e.yyx) - map(p - e.yyx)));
}

// Studio around the crystal: soft boxes and colored strip lights (world space).
vec3 env(vec3 d) {
  vec3 c = mix(vec3(.012, .016, .035), vec3(.04, .06, .12), smoothstep(-.4, .9, d.y));
  c += vec3(1.3, 1.4, 1.6) * pow(max(dot(d, normalize(vec3(-.3, 1., .25))), 0.), 24.);
  c += vec3(.2, .7, 1.5) * pow(max(dot(d, normalize(vec3(-1., .15, -.2))), 0.), 6.) * .9;
  c += vec3(1.3, .3, 1.) * pow(max(dot(d, normalize(vec3(1., -.05, -.3))), 0.), 6.) * .8;
  c += vec3(1.5, 1.3, 1.1) * pow(max(dot(d, normalize(vec3(.6, .3, 1.))), 0.), 40.) * 1.5;
  c += vec3(.9, .7, .2) * pow(max(dot(d, normalize(vec3(.2, -1., .3))), 0.), 8.) * .25;
  return c;
}

float coreGlow(vec3 q) {
  return exp(-dot(q, q) * 9.) * (1.2 + .3 * sin(uTime * 2.) + uEnergy * 1.2);
}

// One wavelength through the crystal, up to two inner bounces.
vec3 refrTrace(vec3 p, vec3 rd, vec3 n, float ior, mat3 toWorld, out float glow) {
  glow = 0.;
  vec3 d = refract(rd, n, 1. / ior);
  vec3 q = p - n * .004;
  vec3 col = vec3(0.);
  float thr = 1.;
  for (int b = 0; b < 2; b++) {
    float t = 0.;
    for (int i = 0; i < 36; i++) {
      vec3 x = q + d * t;
      float h = -map(x);
      glow += coreGlow(x) * max(h, .003) * 1.4;
      if (h < .0015) break;
      t += max(h, .003);
    }
    q += d * t;
    vec3 n2 = -nrm(q);
    vec3 o = refract(d, n2, ior);
    if (dot(o, o) < .01) {
      d = reflect(d, n2);
      q += d * .004;
      thr *= .9;
      continue;
    }
    float f = pow(1. - max(dot(-d, n2), 0.), 5.);
    col += env(toWorld * o) * thr * (1. - f);
    thr *= f;
    d = reflect(d, n2);
    q += d * .004;
  }
  col += env(toWorld * d) * thr * .6;
  return col;
}

vec3 shadeCrystal(vec3 p, vec3 rd, mat3 toWorld) {
  vec3 n = nrm(p);
  float fr = .04 + .96 * pow(1. - max(dot(-rd, n), 0.), 5.);
  vec3 rf = toWorld * reflect(rd, n);
  vec3 refl = env(rf);
  float gr, gg, gb;
  vec3 r = refrTrace(p, rd, n, 1.42, toWorld, gr);
  vec3 g = refrTrace(p, rd, n, 1.52, toWorld, gg);
  vec3 b = refrTrace(p, rd, n, 1.66, toWorld, gb);
  vec3 tr = vec3(r.r, g.g, b.b) * vec3(.92, .96, 1.);
  vec3 core = vec3(.45, .75, 1.) * gb * .55 + vec3(1., .5, .9) * gr * .25;
  float sp = pow(max(dot(rf, normalize(vec3(.6, .3, 1.))), 0.), 120.) * 6.
           + pow(max(dot(rf, normalize(vec3(-.3, 1., .25))), 0.), 60.) * 3.;
  return mix(tr * 1.25, refl, fr) + core + vec3(sp);
}

// Distance along the ray to the bounding sphere of the crystal, or -1.
float bound(vec3 ro, vec3 rd, float r) {
  float b = dot(ro, rd), c = dot(ro, ro) - r * r, d = b * b - c;
  return d < 0. ? -1. : -b - sqrt(d);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = sceneUv(frag);
  float a0 = uTime * .45 + .6;
  mat3 M = rotX(.18) * rotY(a0) * rotZ(.08);
  mat3 W = rotZ(-.08) * rotY(-a0) * rotX(-.18);
  vec3 ro = vec3(0., .05, 7.8), rd = normalize(vec3(uv, -1.75));
  vec3 oro = M * ro, ord = M * rd;
  float t = 0., dm = 1e3;
  bool hit = false;
  float tb = bound(oro, ord, 1.45);
  if (tb > 0.) {
    t = tb;
    for (int i = 0; i < 48; i++) {
      float h = map(oro + ord * t);
      dm = min(dm, h);
      if (h < .001) { hit = true; break; }
      t += h;
      if (t > 11.) break;
    }
  } else {
    // Closest approach to the center stands in for the glow distance.
    dm = length(cross(ord, -oro)) - 1.;
  }

  // Backdrop: deep blue space and dispersed light beams out of the crystal.
  float a = atan(uv.y, uv.x);
  float rr = length(uv);
  vec3 col = vec3(.008, .011, .024) + vec3(.02, .03, .07) * exp(-rr * rr * 3.);
  float beam = .16 + .14 * uEnergy;
  for (int k = 0; k < 6; k++) {
    float fk = float(k);
    float ang = fk * 1.047 + .35 + .15 * sin(fk * 3.1) + uTime * .05;
    float da = abs(mod(a - ang + PI, 2. * PI) - PI);
    float w = .012 + .03 * rr;
    vec3 hue = .5 + .5 * cos(6.283 * (fk / 6. + vec3(0., .33, .67)));
    float dust = .6 + .4 * hash(floor(uv * 220.));
    col += hue * exp(-da * da / (w * w * .5)) * smoothstep(.12, .3, rr) * exp(-rr * 1.4) * beam * dust;
  }

  // Polished floor with a faint grid and the crystal's reflection.
  if (rd.y < 0.) {
    float tf = (-1.35 - ro.y) / rd.y;
    vec3 fp = ro + rd * tf;
    if (!hit || tf < t) {
      vec2 gl = abs(fract(fp.xz * 1.2) - .5);
      float line = smoothstep(.49, .5, max(gl.x, gl.y));
      float fade = exp(-length(fp.xz) * .35);
      col += vec3(.15, .3, .6) * line * fade * .25;
      vec3 rd2 = reflect(rd, vec3(0., 1., 0.));
      vec3 o2 = M * fp, d2 = M * rd2;
      float dm2 = 1e3;
      float t2 = max(bound(o2, d2, 1.45), 0.);
      if (bound(o2, d2, 1.45) > 0.) {
        for (int i = 0; i < 32; i++) {
          float h = map(o2 + d2 * t2);
          dm2 = min(dm2, h);
          if (h < .003) break;
          t2 += h;
          if (t2 > 8.) break;
        }
      }
      col += vec3(.5, .6, 1.) * exp(-dm2 * 14.) * .18 * fade;
      col += vec3(.6, .75, 1.) * exp(-length(fp.xz) * 1.4) * .05;
    }
  }

  // Glow from the distance to the center: smooth everywhere (the marched
  // minimum would show the edge of the bounding sphere).
  dm = max(length(cross(ord, -oro)) - .72, 0.);
  col += vec3(.35, .5, 1.) * exp(-dm * 7.) * (.18 + .1 * uEnergy) + vec3(1., .45, .9) * exp(-dm * 18.) * .08;
  if (hit) col = shadeCrystal(oro + ord * t, ord, W);
  fragColor = finish(col * 1.05, frag);
}
