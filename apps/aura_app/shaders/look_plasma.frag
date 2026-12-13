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
// Plasma look: a living ball of plasma with orbiting rings of sparks.

vec3 fire(float x) {
  return clamp(vec3(1.6 * x * x * x + .3 * x, .9 * x * x + .2 * x * x * x, .9 * x + .6 * x * x), 0., 4.)
       * vec3(1., .55, 1.25);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = sceneUv(frag);
  vec3 ro = vec3(0., 0., 4.4), rd = normalize(vec3(uv, -1.6));
  vec3 col = vec3(.012, .006, .025) + vec3(.05, .02, .09) * exp(-dot(uv, uv) * 4.);
  float rad = .5 + .03 * uEnergy;
  float b = dot(ro, rd), c = dot(ro, ro) - .85 * .85;
  float disc = b * b - c;
  vec3 acc = vec3(0.);
  float tr = 1.;
  if (disc > 0.) {
    float t0 = -b - sqrt(disc), t1 = -b + sqrt(disc);
    float dt = (t1 - t0) / 30.;
    float j = hash(frag);
    float ang = uTime * .25;
    mat2 spin = mat2(cos(ang), -sin(ang), sin(ang), cos(ang));
    for (int i = 0; i < 30; i++) {
      vec3 p = ro + rd * (t0 + dt * (float(i) + j));
      float r = length(p);
      vec3 q = p * 2.2;
      q.xz = spin * q.xz;
      float n = fbm(q + vec3(0., uTime * .3, 0.) + fbm(q * 1.7 - uTime * .2) * 1.6);
      float shell = smoothstep(rad + .02, rad - .25, r) * smoothstep(.0, .6, n);
      float fil = pow(max(n - .45, 0.) * 3.2, 2.6) * smoothstep(.85, rad, r) * (1.2 + uEnergy);
      float dens = shell * (.55 + n * 1.4) + fil;
      vec3 e = fire(clamp(n * 1.15 + shell * .35, 0., 1.3)) * dens;
      acc += e * tr * dt * 2.6;
      tr *= exp(-dens * dt * 2.2);
    }
    acc += vec3(1., .8, 1.) * exp(-pow(length(cross(rd, -ro)), 2.) * 28.) * (1.1 + .6 * uEnergy);
  }
  col = col * tr + acc;
  float rr = length(uv);
  col += vec3(.7, .35, 1.) * exp(-max(rr - .2, 0.) * 9.) * .15;
  for (int k = 0; k < 3; k++) {
    float fk = float(k);
    float tilt = .28 + fk * .07;
    float r0 = .3 + fk * .045;
    vec2 e = vec2(uv.x, uv.y / tilt);
    float d = abs(length(e) - r0) * tilt;
    float a = atan(e.y, e.x);
    float sp = pow(.5 + .5 * sin(a * 90. + uTime * (2. + fk) + fk * 7.), 18.);
    float front = uv.y < 0. ? 1. : smoothstep(.2, .28, rr);
    col += vec3(.75, .55, 1.) * exp(-d * d * 9e4) * (.15 + sp) * (.35 + .2 * uEnergy) * front;
  }
  fragColor = finish(col * 1.1, frag);
}
