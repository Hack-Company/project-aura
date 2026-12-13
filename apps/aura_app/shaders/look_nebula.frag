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
// Rift look: a tear in space opening on galaxies, stars and thin nebulae.
mat2 r2(float a){return mat2(cos(a),-sin(a),sin(a),cos(a));}
vec3 starCol(float h){return mix(mix(vec3(.65,.75,1.),vec3(1.,.95,.9),smoothstep(.2,.5,h)),vec3(1.,.75,.5),smoothstep(.75,1.,h));}
vec3 stars(vec3 d,float sc,float dens,float br){vec3 sd=d*sc;vec3 cp=floor(sd);vec3 fp=fract(sd)-.5;float h=h3(cp);
 float s=step(1.-dens,h);vec3 off=vec3(h3(cp+1.),h3(cp+2.),h3(cp+3.))-.5;float dd=length(fp-off*.6);
 return starCol(h3(cp+7.))*s*exp(-dd*dd*120.)*br*(.4+.6*h3(cp+5.));}
vec3 galaxy(vec3 d,vec3 c,float size,float tilt,float rot){vec3 v=d-c;vec2 p=v.xy/size;p=r2(rot)*p;p.y/=tilt;float r=length(p);
 float a=atan(p.y,p.x);float arm=.5+.5*cos(2.*a-log(r+.001)*5.);float disk=exp(-r*3.5)*(.35+.65*arm*smoothstep(.0,.3,r));
 float core=exp(-r*r*60.);return (vec3(.75,.8,1.)*disk+vec3(1.,.85,.6)*core*1.5)*smoothstep(1.2,.0,r);}
vec3 deep(vec3 d){
 vec3 c=vec3(.002,.003,.01);
 // faint thin nebula wisps in varied colors
 float n=fbm(d*4.+fbm(d*2.)*1.5);float wisp=pow(max(n-.55,0.)*3.,2.);
 vec3 nc=mix(vec3(.1,.35,.9),vec3(.9,.25,.5),smoothstep(.3,.7,fbm(d*2.5+3.)));nc=mix(nc,vec3(1.,.6,.25),smoothstep(.6,.8,fbm(d*3.+7.)));
 c+=nc*wisp*1.2;
 // milky band
 c+=vec3(.25,.22,.3)*exp(-pow(dot(d,normalize(vec3(.4,1.,.2)))*6.,2.))*fbm(d*12.)*.5;
 c+=stars(d,40.,.1,2.6)+stars(d,60.,.08,2.2)+stars(d,140.,.05,1.4)+stars(d,320.,.04,.9);
 c+=galaxy(d,normalize(vec3(.02,.1,-1.)),.07,.45,.6)*1.6;
 c+=galaxy(d,normalize(vec3(-.04,-.12,-1.)),.03,.7,2.)*1.2;
 c+=galaxy(d,normalize(vec3(.06,-.24,-1.)),.02,.35,-1.)*1.;
 return c;}
void main(){vec2 frag=FlutterFragCoord().xy;vec2 uv=sceneUv(frag);
 vec3 ro=vec3(0.,0.,3.),rd=normalize(vec3(uv,-1.6));
 float ay=.55*sin(uTime*.2)+.3,ax=.15;vec3 n=normalize(vec3(sin(ay),sin(ax),cos(ay)));
 float tp=-dot(ro,n)/dot(rd,n);vec3 hp=ro+rd*tp;
 vec3 ux=normalize(cross(vec3(0,1,0),n)),uy=cross(n,ux);vec2 q=vec2(dot(hp,ux),dot(hp,uy));
 q=r2(.25)*q;
 float edgeN=fbm(vec3(q*7.,uTime*.25))*.11+fbm(vec3(q*22.,uTime*.5))*.035;
 float y=q.y/.62;float width=.23*(1.-y*y);
 float sdf=(abs(q.x+sin(q.y*5.+1.)*.03)-width*(.75+edgeN*6.))/.17;
 sdf=max(sdf,abs(y)-1.);
 vec3 col=vec3(.004,.005,.012);
 vec3 sd=rd*70.;float st=step(.993,h3(floor(sd)))*exp(-dot(fract(sd)-.5,fract(sd)-.5)*40.);col+=vec3(.8,.85,1.)*st*.3;
 col+=vec3(.02,.02,.05)*exp(-dot(uv,uv)*2.5);
 float inside=smoothstep(.02,-.02,sdf);
 // looking through the tear into another, deeper sky: parallax from the plane tilt
 vec3 dir=normalize(vec3(q*.55+rd.xy*.25,-1.));
 vec3 inner=deep(dir)*(.7+.3*smoothstep(0.,-.6,sdf));
 col=mix(col,inner,inside);
 float rim=exp(-abs(sdf)*26.)*1.3+exp(-abs(sdf)*8.)*.25;
 float flick=.7+.6*fbm(vec3(q*12.,uTime*1.2));
 col+=mix(vec3(.4,.6,1.6),vec3(1.2,.55,1.3),.5+.5*sin(q.y*6.+uTime))*rim*flick*(1.+.6*uEnergy);
 col+=vec3(1.)*exp(-abs(sdf)*90.)*.8;
 col*=1.-.6*exp(-max(sdf,0.)*10.)*step(0.,sdf);
 col+=vec3(.25,.3,.8)*exp(-max(sdf,0.)*3.)*.08;
 for(int k=0;k<28;k++){float fk=float(k);float a=hash(vec2(fk,1.))*6.283;float life=fract(uTime*.05*(.5+hash(vec2(fk,2.)))+hash(vec2(fk,3.)));
  vec2 pos=vec2(cos(a),sin(a))*(.55-life*.45)*vec2(1.,.8);float d=length(uv-pos);
  col+=vec3(.7,.8,1.)*exp(-d*d*1.5e5)*life*.9;}
 fragColor=finish(col,frag);}
