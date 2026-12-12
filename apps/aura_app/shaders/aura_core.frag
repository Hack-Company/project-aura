// Aura's core: a raymarched energy sphere inside three metallic orbits,
// lit by a key light and by the core itself. Original design.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uColor;
uniform float uEnergy;

out vec4 fragColor;

const float R = 0.42;          // core radius
const vec3 L = vec3(-0.48, 0.62, 0.62); // key light (normalized below)

mat2 rot(float a) {
  float c = cos(a), s = sin(a);
  return mat2(c, -s, s, c);
}

float hash(vec3 p) {
  p = fract(p * 0.3183099 + 0.1);
  p *= 17.0;
  return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
  vec3 i = floor(x);
  vec3 f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
        mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
    mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
        mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y),
    f.z);
}

float fbm(vec3 p) {
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * noise(p);
    p = p * 2.02 + vec3(1.7, 9.2, 3.1);
    a *= 0.5;
  }
  return v;
}

// Orbit i in its own frame: tilted, then spinning.
vec3 orbitSpace(vec3 p, int i, float t) {
  if (i == 0) {
    p.yz = rot(1.15) * p.yz;
    p.xy = rot(0.35) * p.xy;
    p.xz = rot(t * 0.9) * p.xz;
  } else if (i == 1) {
    p.yz = rot(1.32) * p.yz;
    p.xy = rot(-0.6) * p.xy;
    p.xz = rot(-t * 0.6) * p.xz;
  } else {
    p.yz = rot(0.92) * p.yz;
    p.xy = rot(1.25) * p.xy;
    p.xz = rot(t * 1.3) * p.xz;
  }
  return p;
}

float torus(vec3 p, float r, float w) {
  vec2 q = vec2(length(p.xz) - r, p.y);
  return length(q) - w;
}

const float RR0 = 0.66;
const float RR1 = 0.76;
const float RR2 = 0.58;

float orbit(vec3 p, int i, float t) {
  vec3 q = orbitSpace(p, i, t);
  if (i == 0) return torus(q, RR0, 0.016);
  if (i == 1) return torus(q, RR1, 0.011);
  return torus(q, RR2, 0.013);
}

// x: distance, y: material (0 core, 1..3 orbit index + 1)
vec2 scene(vec3 p, float t, float radius) {
  vec2 d = vec2(length(p) - radius, 0.0);
  for (int i = 0; i < 3; i++) {
    float o = orbit(p, i, t);
    if (o < d.x) d = vec2(o, float(i + 1));
  }
  return d;
}

vec3 normalAt(vec3 p, float t, float radius) {
  vec2 e = vec2(0.0015, 0.0);
  return normalize(vec3(
    scene(p + e.xyy, t, radius).x - scene(p - e.xyy, t, radius).x,
    scene(p + e.yxy, t, radius).x - scene(p - e.yxy, t, radius).x,
    scene(p + e.yyx, t, radius).x - scene(p - e.yyx, t, radius).x));
}

// Studio-like surroundings for reflections: dark floor, soft top light.
vec3 env(vec3 d) {
  float up = clamp(d.y * 0.5 + 0.5, 0.0, 1.0);
  vec3 c = mix(vec3(0.01, 0.015, 0.03), vec3(0.10, 0.14, 0.22), up * up);
  c += vec3(0.9) * pow(max(dot(d, normalize(L)), 0.0), 24.0);
  return c;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = (frag - 0.5 * uSize) / uSize.y;
  uv.y = -uv.y;
  float t = uTime;
  float e = uEnergy;
  vec3 light = normalize(L);
  float radius = R * (1.0 + 0.035 * e * sin(t * 7.0));

  vec3 ro = vec3(0.0, 0.0, 3.4);
  vec3 rd = normalize(vec3(uv, -1.9));

  float dist = 0.0;
  float closest = 10.0; // to the core, for the halo
  vec2 hit = vec2(-1.0);
  vec3 p = ro;
  for (int i = 0; i < 90; i++) {
    p = ro + rd * dist;
    vec2 s = scene(p, t, radius);
    closest = min(closest, length(p) - radius);
    if (s.x < 0.0008) {
      hit = s;
      break;
    }
    dist += s.x;
    if (dist > 6.0) break;
  }

  vec3 col = vec3(0.0);
  float alpha = 0.0;
  if (hit.y == 0.0) {
    // The core: flowing plasma under a glassy skin.
    vec3 n = normalize(p);
    vec3 q = n;
    q.xz = rot(t * 0.25) * q.xz;
    q.yz = rot(t * 0.11) * q.yz;
    float f = fbm(q * 2.6 + vec3(0.0, t * 0.35, t * 0.2));
    float g = fbm(q * 5.5 - vec3(t * 0.5, 0.0, 0.0));
    float veins = smoothstep(0.035, 0.0, abs(f - 0.5)) * (0.6 + 0.8 * e);
    float facing = max(dot(n, -rd), 0.0);
    float fres = pow(1.0 - facing, 3.0);
    vec3 hot = mix(uColor, vec3(1.0), 0.35);
    vec3 deep = uColor * uColor; // more saturated body
    vec3 emit = mix(deep * 0.25, uColor, f * f * 1.6) * (0.45 + 0.6 * facing);
    emit += hot * veins * 1.1 + deep * g * 0.18;
    // Glass skin: reflection of the room, sharp highlight, lit rim.
    vec3 refl = env(reflect(rd, n));
    float spec = pow(max(dot(reflect(rd, n), light), 0.0), 90.0);
    col = emit + refl * (0.05 + 0.6 * fres) + vec3(spec) * 1.2;
    col += uColor * fres * 0.8;
    alpha = 1.0;
  } else if (hit.y > 0.0) {
    // Orbits: brushed metal lit by the key light and by the core.
    int i = int(hit.y) - 1;
    vec3 n = normalAt(p, t, radius);
    vec3 q = orbitSpace(p, i, t);
    float ang = atan(q.z, q.x);
    vec3 toCore = normalize(-p);
    float coreLight = max(dot(n, toCore), 0.0) / (1.0 + 3.0 * dot(p, p));
    float diff = max(dot(n, light), 0.0);
    float spec = pow(max(dot(reflect(rd, n), light), 0.0), 48.0);
    float fres = pow(1.0 - max(dot(n, -rd), 0.0), 4.0);
    vec3 metal = vec3(0.16, 0.18, 0.22);
    col = metal * (0.04 + 0.45 * diff) + uColor * coreLight * 2.2;
    col += vec3(spec) * 0.9 + env(reflect(rd, n)) * (0.12 + 0.5 * fres);
    // Data pulses running along the orbit.
    float n_ = 9.0 + float(i) * 4.0;
    float dash = smoothstep(0.82, 0.98, sin(ang * n_ - t * (1.5 + float(i)) * (0.6 + e)));
    col += mix(uColor, vec3(1.0), 0.3) * dash * (0.9 + 0.9 * e);
    alpha = 1.0;
  }

  // Halo and light scattered around the core (also seen through gaps).
  float c = max(closest, 0.0);
  vec3 halo = uColor * (0.45 * exp(-c * 5.0) + 0.45 * exp(-c * 18.0)) * (0.7 + 0.5 * e);
  // Fade out before the edges of the square: no visible box.
  halo *= smoothstep(0.5, 0.36, length(uv));
  col += halo * (1.0 - alpha * 0.6);
  alpha = max(alpha, clamp(max(max(halo.r, halo.g), halo.b), 0.0, 1.0));

  // Filmic tone map and display gamma.
  col = vec3(1.0) - exp(-col * 1.05);
  col = pow(col, vec3(1.0 / 2.2));
  fragColor = vec4(col * alpha, alpha);
}
