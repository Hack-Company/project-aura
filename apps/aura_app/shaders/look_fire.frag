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
// Fire look: one wide living flame, blue at the root, tongues breaking off.
// realistic candle-like big flame (no logs)
vec3 bbody(float t){ // approx blackbody 800K..2000K, t 0..1
 t=clamp(t,0.,1.);
 vec3 c=vec3(1.,.18,.02)*smoothstep(.0,.25,t);
 c=mix(c,vec3(1.,.48,.10),smoothstep(.2,.5,t));
 c=mix(c,vec3(1.,.78,.38),smoothstep(.45,.8,t));
 c=mix(c,vec3(1.,.95,.82),smoothstep(.8,1.,t));
 return c*(.3+3.2*t*t);}
float flameD(vec3 q,out float temp,out float blue){
 float h=q.y+.45; temp=0.;blue=0.;
 if(h<0.||h>1.5)return 0.;
 // turbulence advected upward, stretched vertically
 vec3 np=vec3(q.x*2.,q.y*1.6-uTime*2.2,q.z*2.);
 vec3 w=vec3(fbm(np*.7+vec3(0.,0.,uTime*.3)),0.,fbm(np*.7+vec3(5.2,1.3,-uTime*.3)))-.5;
 vec3 qq=q+w*vec3(.55,0.,.55)*smoothstep(0.,1.,h);
 float n=fbm(vec3(qq.x*3.6,qq.y*3.2-uTime*3.2,qq.z*3.6));
 // teardrop envelope: round base, tapering tip
 float rad=1.32*pow(clamp(h/1.25,0.,1.),.35)*pow(clamp(1.-h/1.25,0.,1.),.9)+.01;
 float r=length(qq.xz);
 float body=1.-r/rad;
 float d=body*1.4+(n-.5)*2.8*smoothstep(.0,.9,h)-.08;d=smoothstep(0.,.35,d);
 // tongues breaking off near the top
 d-=smoothstep(.55,1.35,h)*(1.-n)*1.2;
 d=clamp(d,0.,1.);
 temp=clamp(body*.75+.2-h*.3+(n-.5)*.5,0.,1.)*smoothstep(.0,.12,h)+.0;
 blue=smoothstep(.16,.0,h)*smoothstep(.0,.04,h)*smoothstep(1.,.2,r/rad);
 return d;}
void main(){vec2 frag=FlutterFragCoord().xy;vec2 uv=sceneUv(frag);
 vec3 ro=vec3(0.,.15,3.6),rd=normalize(vec3(uv,-1.6));
 float flick=.9+.25*uEnergy+.1*sin(uTime*11.)*sin(uTime*6.1)+.05*sin(uTime*2.3);
 vec3 col=vec3(.006,.004,.004);
 // warm light on the dark floor
 if(rd.y<-.02){float tf=(-.5-ro.y)/rd.y;vec3 fp=ro+rd*tf;float d=length(fp.xz);
  col+=vec3(1.,.45,.15)*.4*flick/(1.+d*d*3.)*exp(-max(d-1.,0.));}
 vec3 acc=vec3(0.);float tr=1.;
 vec3 oc=ro-vec3(0.,.25,0.);float b=dot(oc,rd),c=dot(oc,oc)-1.75*1.75;float dsc=b*b-c;
 if(dsc>0.){float t0=max(-b-sqrt(dsc),0.),t1=-b+sqrt(dsc);float dt=(t1-t0)/48.;float j=hash(frag);
  for(int i=0;i<48;i++){vec3 q=ro+rd*(t0+dt*(float(i)+j));float temp,blue;float d=flameD(q,temp,blue);
   vec3 e=bbody(temp)*d+vec3(.15,.35,1.)*blue*1.6;
   acc+=e*tr*dt*4.*flick;tr*=exp(-d*dt*2.5);}}
 col=col*tr+acc;
 // soft halo (bloom)
 float hl=length((uv-vec2(0.,.07))*vec2(.45,.75));
 col+=vec3(1.,.5,.15)*exp(-hl*6.)*.16*flick+vec3(1.,.35,.08)*exp(-hl*2.2)*.05;
 // a few rising sparks
 for(int k=0;k<18;k++){float fk=float(k);float s=hash(vec2(fk,3.1));float life=fract(uTime*.22*(.5+s)+hash(vec2(fk,7.)));
  vec2 pos=vec2((hash(vec2(fk,1.))-.5)*.4+sin(life*9.+fk)*.05*life,.18+life*.55);
  float d=length(uv-pos);col+=vec3(1.,.6,.2)*exp(-d*d*4e5)*(1.-life)*1.5;}
 fragColor=finish(col,frag);}
