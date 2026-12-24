package com.jongseowon.frameeditor.media

import android.content.Context
import com.jongseowon.frameeditor.model.ClipTimeMap
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.AndroidClipEffect

/** Android GPU equivalents of Apple effects; each program only compiles its selected effect. */
internal object CatalogEffectShader {
    val bodies = mapOf(
        "zoom_in" to "c=sampleAt(camera(1.0+0.2*p,vec2(0.0),0.0)).rgb;",
        "zoom_out" to "c=sampleAt(camera(1.2-0.2*p,vec2(0.0),0.0)).rgb;",
        "pulse_zoom" to "c=sampleAt(camera(1.0+0.08*pow(max(0.0,cos(t*12.566)),6.0),vec2(0.0),0.0)).rgb;",
        "shake" to "c=sampleAt(camera(1.04,vec2(0.012*sin(t*37.0),0.012*cos(t*29.0)),0.0)).rgb;",
        "flash" to "c*=exp2(pow(max(0.0,cos(t*6.283)),18.0)*2.0);",
        "flicker" to "c*=exp2(sin(t*31.0)*0.14+sin(t*17.0)*0.12);",
        "beat" to "c*=exp2(0.55*pow(max(0.0,cos(t*12.566)),6.0));",
        "sway" to "c=sampleAt(camera(1.04,vec2(0.0),0.045*sin(t*2.199+0.7))).rgb;",
        "handheld" to "c=sampleAt(camera(1.08,vec2(0.017*sin(t*8.168)+0.008*sin(t*23.248),0.018*sin(t*10.681+0.8)),0.014*sin(t*13.823))).rgb;",
        "impact_zoom" to "c=sampleAt(camera(1.0+0.29*exp(-fract(t*0.9)*7.0),vec2(0.0),0.0)).rgb;",
        "breathing_zoom" to "c=sampleAt(camera(1.075+0.06*sin(t*1.571+0.6),vec2(0.0),0.0)).rgb;",
        "pendulum" to "c=sampleAt(camera(1.16,vec2(0.065*sin(t*2.827+0.8),0.0),0.0)).rgb;",
        "vertical_drift" to "c=sampleAt(camera(1.15,vec2(0.0,0.06*sin(p*6.283+0.8)),0.0)).rgb;",
        "orbit" to "c=sampleAt(camera(1.16,0.05*vec2(sin(t*2.199),cos(t*2.199)),0.035*sin(t*2.199))).rgb;",
        "elastic_zoom" to "float f=fract(t*0.7);vec2 q=(uv-0.5)/vec2(1.0+0.055*sin(t*8.796),1.0-0.04*sin(t*8.796));c=sampleAt(0.5+q/(1.12+0.12*exp(-f*3.0)*cos(f*15.708))).rgb;",
        "noise" to "c+=vec3((hash(floor(uv*uSize)+floor(t*30.0))-0.5)*0.24);",
        "vignette" to "c*=1.0-0.70*smoothstep(0.22,0.85,length(uv-0.5));",
        "sepia" to "c=mix(c,vec3(dot(c,vec3(0.393,0.769,0.189)),dot(c,vec3(0.349,0.686,0.168)),dot(c,vec3(0.272,0.534,0.131))),0.85);",
        "mono" to "c=vec3(luma(c));",
        "noir" to "c=vec3(clamp((luma(c)-0.5)*1.65+0.5,0.0,1.0));",
        "fade" to "c=grade(c,0.68,0.78,vec3(1.0),vec3(0.09));",
        "film_dust" to "c=mix(c,vec3(0.94,0.88,0.74),dust(uv,t));",
        "film_scratches" to "c=mix(c,vec3(0.94,0.88,0.74),max(dust(uv,t),scratch(uv,t)));",
        "super8" to "c=grade(c,0.78,1.16,vec3(1.08,0.94,0.78),vec3(0.035,0.015,0.0));c*=1.0-0.55*smoothstep(0.2,0.8,length(uv-0.5));c=mix(c,vec3(0.94,0.84,0.60),max(dust(uv,t),scratch(uv,t)));",
        "washed_90s" to "c=grade(c,0.68,0.86,vec3(0.96,0.97,0.90),vec3(0.10,0.07,0.12));",
        "matte_film" to "c=grade(c,0.65,0.78,vec3(1.0),vec3(0.06));",
        "film_burn" to "c=glow(c,vec3(1.0,0.36,0.08),vec2(0.12+0.13*sin(t*2.827),0.75),0.8,0.78);",
        "dream" to "c+=max(vec3(0.0),soft(uv,0.015)-0.45)*0.55;c=mix(c,soft(uv,0.007),0.18);",
        "bloom" to "c+=max(vec3(0.0),soft(uv,0.02)-0.35)*0.90;",
        "light_leak" to "c=glow(c,vec3(1.0,0.25,0.22),vec2(-0.09,0.4+0.28*sin(t*2.513)),0.7,0.56);",
        "golden_flare" to "c=glow(c,vec3(1.0,0.89,0.55),vec2(0.85+0.15*sin(t*1.257),0.89),0.9,0.65);c=glow(c,vec3(1.0,0.64,0.28),vec2(0.35),0.22,0.22);",
        "blue_flare" to "c=glow(c,vec3(0.36,0.71,1.0),vec2(0.72+0.18*sin(t*1.885),0.8),0.7,0.65);",
        "soft_spotlight" to "c=grade(c,0.92,1.1,vec3(1.0),vec3(-0.14));c=glow(c,vec3(1.0,0.95,0.83),vec2(0.5+0.25*sin(t*1.696),0.65),0.62,0.48);",
        "rainbow_leak" to "for(int i=0;i<4;i++){float f=float(i);c=glow(c,0.5+0.5*cos(vec3(0.0,2.094,4.188)+f*1.6),vec2(f/3.0+0.10*sin(t*1.571),0.9),0.52,0.4);}",
        "neon_glow" to "c=grade(hue(c,0.45*sin(t*1.885)),1.8,1.25,vec3(1.0),vec3(0.0));c+=max(vec3(0.0),soft(uv,0.025)-0.4)*0.9;",
        "soft_halo" to "c=glow(c,vec3(1.0,0.96,0.86),vec2(0.5),0.77,0.38);",
        "duotone_light" to "c=glow(c,vec3(0.96,0.22,0.60),vec2(0.06,0.6),0.82,0.5);c=glow(c,vec3(0.14,0.73,1.0),vec2(0.97,0.4+0.2*sin(t*1.571)),0.68,0.45);",
        "light_sweep" to "c=glow(c,vec3(1.0,1.0,0.9),vec2(fract(t*0.36+0.2),0.55),0.56,0.48);",
        "prism_light" to "float sh=0.003+0.006*abs(sin(t*3.77));c=vec3(sampleAt(uv+vec2(sh,0.0)).r,sampleAt(uv-vec2(sh*0.5,0.0)).gb);c=glow(c,vec3(0.8,0.55,1.0),vec2(0.8,0.7),0.6,0.36);",
        "warm" to "c=grade(c,0.92,1.05,vec3(1.12,1.02,0.83),vec3(0.03));",
        "cool" to "c=grade(c,1.08,1.05,vec3(0.85,1.01,1.13),vec3(0.0));",
        "vivid" to "c=grade(c,1.55,1.1,vec3(1.0),vec3(0.0));",
        "teal_orange" to "c=grade(vec3(dot(c,vec3(1.14,0.04,-0.10)),dot(c,vec3(-0.04,1.04,0.05)),dot(c,vec3(-0.13,0.21,0.93)))+vec3(0.01,0.025,0.02),1.15,1.12,vec3(1.0),vec3(0.0));",
        "pastel" to "c=grade(c,0.60,0.85,vec3(0.9,0.93,1.0),vec3(0.12,0.12,0.10));",
        "sakura" to "c=grade(c,0.86,0.92,vec3(1.07,0.86,1.03),vec3(0.09,0.025,0.08));",
        "ocean" to "c=grade(c,1.06,1.0,vec3(0.81,1.01,1.16),vec3(0.0,0.04,0.055));",
        "earth" to "c=grade(c,0.76,1.08,vec3(1.04,0.98,0.72),vec3(0.035,0.025,0.0));",
        "moonlight" to "c=grade(c,0.54,1.24,vec3(0.68,0.81,1.13),vec3(0.0,0.0,0.05));",
        "golden_hour" to "c=grade(c,1.08,0.97,vec3(1.13,1.02,0.70),vec3(0.085,0.025,0.0));",
        "lavender" to "c=grade(c,0.72,0.94,vec3(1.01,0.82,1.14),vec3(0.05,0.045,0.09));",
        "high_contrast" to "c=grade(c,1.13,1.55,vec3(1.0),vec3(0.0));",
        "hue_cycle" to "c=hue(c,fract(t*0.22+0.16)*6.283);",
        "swirl" to "vec2 q=aspect(uv-0.5);float a=2.0*sin(t*2.0)*pow(max(0.0,1.0-length(q)/0.45),2.0);c=sampleAt(0.5+unaspect(rot(q,a))).rgb;",
        "crystal" to "c=sampleAt(cell(uv,70.0)).rgb;",
        "fisheye" to "vec2 q=aspect(uv-0.5);float f=max(0.0,1.0-length(q)/0.72);c=sampleAt(0.5+unaspect(q*(1.0-0.65*f*f))).rgb;",
        "pinch" to "vec2 q=aspect(uv-0.5);float f=max(0.0,1.0-length(q)/0.70);c=sampleAt(0.5+unaspect(q*(1.0+0.62*f*f))).rgb;",
        "ripple" to "vec2 q=uv;float y=uv.y-0.5-0.27*sin(t*3.456);q.y+=0.055*sin(y*28.0+0.3)*exp(-y*y*22.0)*sin(t*5.027+0.9);c=sampleAt(q).rgb;",
        "vortex" to "vec2 q=aspect(uv-0.5);c=sampleAt(0.5+unaspect(rot(q,(2.1+1.2*sin(t*2.827))*max(0.0,1.0-length(q)/0.68)))).rgb;",
        "torus" to "vec2 q=aspect(uv-0.5);float r=length(q);c=sampleAt(0.5+unaspect(q*(1.0-0.35*exp(-pow((r-0.33)/0.15,2.0))))).rgb;",
        "stretch_h" to "c=sampleAt(vec2(0.5+(uv.x-0.5)/1.28,uv.y)).rgb;",
        "stretch_v" to "c=sampleAt(vec2(uv.x,0.5+(uv.y-0.5)/1.28)).rgb;",
        "circular_wrap" to "vec2 q=aspect(uv-0.5);c=sampleAt(0.5+unaspect(rot(q,0.8*max(0.0,1.0-length(q)/0.38)))).rgb;",
        "glass_blocks" to "vec2 g=grid(18.0);c=sampleAt((floor(uv*g)+0.5)/g).rgb;c=grade(c,0.92,1.22,vec3(1.0),vec3(0.0));c*=1.0-0.1*step(0.88,fract(uv.x*g.x));",
        "hex_glass" to "c=sampleAt(hexCell(uv,20.0)).rgb;",
        "wobble" to "vec2 center=vec2(0.5+0.13*sin(t*4.084),0.5+0.10*sin(t*5.027));vec2 q=aspect(uv-center);float f=max(0.0,1.0-length(q)/0.65);c=sampleAt(center+unaspect(q*(1.0-0.35*sin(t*5.655+0.9)*f*f))).rgb;",
        "blur" to "c=soft(uv,0.010);",
        "motion_blur" to "c=directional(uv,vec2(0.025,0.0));",
        "zoom_blur" to "c=directional(uv,(uv-0.5)*0.12);",
        "vertical_blur" to "c=directional(uv,unaspect(vec2(0.0,0.08)));",
        "diagonal_blur" to "c=directional(uv,unaspect(vec2(0.063,0.063)));",
        "disc_blur" to "c=soft(uv,0.026);",
        "soft_focus" to "c=mix(c,soft(uv,0.045),0.6)+0.06;",
        "tilt_shift" to "c=mix(c,soft(uv,0.04),smoothstep(0.09,0.37,abs(uv.y-0.5)));",
        "radial_focus" to "c=mix(c,soft(uv,0.04),smoothstep(0.12,0.55,length(uv-0.5)));",
        "blur_pulse" to "c=soft(uv,0.009+0.035*(0.5+0.5*sin(t*5.027)));",
        "mosaic" to "vec2 g=grid(45.0);c=sampleAt((floor(uv*g)+0.5)/g).rgb;",
        "crt_green" to "c=grade(c,0.0,1.28,vec3(0.28,1.1,0.32),vec3(0.0,0.05,0.0));c*=1.0-(0.24+0.04*sin(t*3.14))*step(0.5,fract(uv.y*grid(83.0).y));",
        "pixel_wave" to "vec2 g=grid(1.0/(0.022+0.018*sin(t*5.027)));c=sampleAt((floor(uv*g)+0.5)/g).rgb;",
        "datamosh_style" to "vec2 g=vec2(12.0,8.0);vec2 id=floor(uv*g);float h=hash(id+floor(t*8.0));if(h>0.65)c=sampleAt(uv+vec2((h-0.82)*0.4,0.03*sin(h*60.0))).rgb;",
        "pixel_sort_style" to "float h=hash(vec2(floor(uv.y*120.0),floor(t*12.0)));if(h>0.68)c=sampleAt(vec2(uv.x+0.1*sin(h*50.0),uv.y)).rgb;",
        "digital_grid" to "vec2 g=fract(uv*grid(48.0));c*=1.0-0.14*max(step(0.85,g.x),step(0.85,g.y));",
        "blueprint_screen" to "c=grade(c,0.10,1.15,vec3(0.38,0.77,1.24),vec3(0.015,0.08,0.18));c=mix(c,vec3(0.52,0.90,1.0),0.14*step(0.85,fract(uv.y*grid(32.0).y)));",
        "invert" to "c=1.0-c;",
        "poster" to "c=floor(c*4.0+0.5)/4.0;",
        "comic" to "c=grade(floor(c*5.0+0.5)/5.0,1.25,1.1,vec3(1.0),vec3(0.0))*(1.0-smoothstep(0.04,0.22,edge(uv)));",
        "edges" to "c=vec3(clamp(edge(uv)*2.5,0.0,1.0));",
        "ink" to "c=vec3(1.0-smoothstep(0.025,0.16,edge(uv)));",
        "pencil" to "c=vec3(clamp(luma(c)/max(0.015,luma(soft(uv,0.012))),0.0,1.0));",
        "halftone" to "vec2 g=grid(90.0);vec2 q=fract(uv*g)-0.5;vec3 base=sampleAt((floor(uv*g)+0.5)/g).rgb;c=mix(vec3(1.0),base,1.0-smoothstep(0.16,0.28+0.20*(1.0-luma(base)),length(q)));",
        "pointillism" to "vec2 g=grid(110.0);vec2 q=fract(uv*g)-0.5;c=mix(vec3(0.94),sampleAt((floor(uv*g)+0.5)/g).rgb,1.0-smoothstep(0.31,0.49,length(q)));",
        "woodcut" to "float v=fract(dot(aspect(uv),vec2(0.796,0.605))*85.0);c=vec3(smoothstep(0.1,0.2,v+grade(c,0.0,1.35,vec3(1.0),vec3(0.0)).r-0.5));",
        "pop_art" to "c=grade(floor(c*3.0+0.5)/3.0,1.8,1.28,vec3(1.0),vec3(0.0));",
        "mirror" to "c=sampleAt(vec2(1.0-uv.x,uv.y)).rgb;",
        "mirror_vertical" to "c=sampleAt(vec2(uv.x,1.0-uv.y)).rgb;",
        "mirror_left" to "c=sampleAt(vec2(min(uv.x,1.0-uv.x),uv.y)).rgb;",
        "mirror_right" to "c=sampleAt(vec2(max(uv.x,1.0-uv.x),uv.y)).rgb;",
        "mirror_top" to "c=sampleAt(vec2(uv.x,max(uv.y,1.0-uv.y))).rgb;",
        "mirror_bottom" to "c=sampleAt(vec2(uv.x,min(uv.y,1.0-uv.y))).rgb;",
        "split_two" to "c=sampleAt(vec2(fract(uv.x*2.0),uv.y)).rgb;",
        "split_four" to "c=sampleAt(fract(uv*2.0)).rgb;",
        "kaleidoscope" to "vec2 q=aspect(uv-0.5);float a=atan(q.y,q.x)+t*0.32;float wedge=1.0472;a=abs(mod(a,wedge)-wedge*0.5);c=sampleAt(0.5+unaspect(length(q)*vec2(cos(a),sin(a)))).rgb;",
        "triangle_tile" to "vec2 q=rot(aspect(uv-0.5),t*0.25)/0.35;vec2 f=fract(q);if(f.x+f.y>1.0)f=1.0-f;c=sampleAt(0.5+unaspect((f-0.33)*0.35)).rgb;",
        "cinema_bars" to "if(uv.y<0.12||uv.y>0.88)c=vec3(0.0);",
        "white_border" to "vec2 q=aspect(min(uv,1.0-uv));if(min(q.x,q.y)<0.035)c=vec3(1.0);",
        "black_border" to "vec2 q=aspect(min(uv,1.0-uv));if(min(q.x,q.y)<0.045)c=vec3(0.0);",
        "film_frame" to "if(uv.x<0.075||uv.x>0.925){c=vec3(0.0);if(min(uv.x,1.0-uv.x)>0.018&&min(uv.x,1.0-uv.x)<0.057&&fract(uv.y*8.0)>0.3&&fract(uv.y*8.0)<0.82)c=vec3(0.86,0.80,0.68);}",
        "letterbox_pulse" to "float bar=0.06+0.045*(0.5+0.5*sin(t*2.513));if(uv.y<bar||uv.y>1.0-bar)c=vec3(0.0);",
        "confetti" to "c=particles(c,0.0);",
        "snow_overlay" to "c=particles(c,1.0);",
        "rain_overlay" to "c=particles(c,2.0);",
        "floating_bokeh" to "c=particles(c,3.0);",
        "sparkle_overlay" to "c=particles(c,4.0);"
    )
    fun fragment(kind: String): String = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec2 uSize;
        uniform vec4 uParams;
        varying vec2 vUv;
        float hash(vec2 q){return fract(sin(dot(q,vec2(12.9898,78.233)))*43758.5453);}
        vec2 aspect(vec2 q){return q*uSize/min(uSize.x,uSize.y);}
        vec2 unaspect(vec2 q){return q*min(uSize.x,uSize.y)/uSize;}
        vec2 grid(float n){return uSize/min(uSize.x,uSize.y)*n;}
        vec2 rot(vec2 q,float a){return mat2(cos(a),sin(a),-sin(a),cos(a))*q;}
        vec2 camera(float z,vec2 d,float a){return 0.5+unaspect(rot(aspect(vUv-0.5-d),a))/z;}
        vec4 sampleAt(vec2 q){return texture2D(uTex,clamp(q,0.5/uSize,1.0-0.5/uSize));}
        float luma(vec3 c){return dot(c,vec3(0.299,0.587,0.114));}
        vec3 grade(vec3 c,float sat,float con,vec3 mul,vec3 bias){c=mix(vec3(luma(c)),c,sat);return ((c-0.5)*con+0.5)*mul+bias;}
        vec3 hue(vec3 c,float a){vec3 axis=normalize(vec3(1.0));return c*cos(a)+cross(axis,c)*sin(a)+axis*dot(axis,c)*(1.0-cos(a));}
        vec3 glow(vec3 c,vec3 color,vec2 at,float radius,float amount){return mix(c,color,amount*(1.0-smoothstep(0.0,radius,length(aspect(vUv-at)))));}
        vec3 directional(vec2 q,vec2 d){vec3 sum=vec3(0.0);for(int i=0;i<9;i++){sum+=sampleAt(q+d*(float(i)/8.0-0.5)).rgb;}return sum/9.0;}
        vec3 soft(vec2 q,float r){vec3 sum=sampleAt(q).rgb*4.0;for(int i=0;i<8;i++){float a=float(i)*0.785398;sum+=sampleAt(q+unaspect(vec2(cos(a),sin(a))*r)).rgb;}return sum/12.0;}
        float edge(vec2 q){vec2 d=2.0/uSize;return length(sampleAt(q+vec2(d.x,0.0)).rgb-sampleAt(q-vec2(d.x,0.0)).rgb)+length(sampleAt(q+vec2(0.0,d.y)).rgb-sampleAt(q-vec2(0.0,d.y)).rgb);}
        float dust(vec2 q,float t){vec2 g=grid(36.0);vec2 id=floor(q*g);float h=hash(id+floor(t*10.0));return step(0.91,h)*(1.0-smoothstep(0.02,0.13,length(fract(q*g)-0.5)))*0.8;}
        float scratch(vec2 q,float t){float h=hash(vec2(floor(q.x*300.0),floor(t*8.0)));return step(0.991,h)*0.48;}
        vec2 cell(vec2 q,float n){vec2 g=grid(n);vec2 base=floor(q*g);float best=10.0;vec2 result=q;for(int y=-1;y<=1;y++){for(int x=-1;x<=1;x++){vec2 id=base+vec2(float(x),float(y));vec2 at=id+vec2(hash(id),hash(id+17.0));float dist=length(q*g-at);if(dist<best){best=dist;result=at/g;}}}return result;}
        vec2 hexCell(vec2 q,float n){vec2 p=aspect(q)*n;vec2 s=vec2(1.0,1.73205);vec2 a=mod(p,s)-s*0.5;vec2 b=mod(p-s*0.5,s)-s*0.5;return q-unaspect((dot(a,a)<dot(b,b)?a:b)/n);}
        vec3 particles(vec3 c,float kind){float t=uParams.y;vec2 q=aspect(vUv);float speed=kind>1.5&&kind<2.5?1.8:0.18;vec2 g=q*(kind>2.5?8.0:18.0)+vec2(0.0,t*speed);vec2 id=floor(g);vec2 local=fract(g)-vec2(hash(id),hash(id+23.0))*0.6-0.2;float d=length(local);float m=0.0;vec3 color=vec3(1.0);if(kind<0.5){m=(1.0-step(0.10,abs(local.x)))*(1.0-step(0.18,abs(local.y)));color=0.5+0.5*cos(vec3(0.0,2.1,4.2)+hash(id)*6.283);}else if(kind<1.5){m=1.0-smoothstep(0.04,0.13,d);}else if(kind<2.5){m=(1.0-smoothstep(0.01,0.04,abs(local.x+local.y*0.15)))*(1.0-smoothstep(0.16,0.45,abs(local.y)));color=vec3(0.65,0.80,1.0);}else if(kind<3.5){m=0.55*(1.0-smoothstep(0.09,0.42,d));color=vec3(1.0,0.79,0.46);}else{m=max((1.0-smoothstep(0.015,0.045,abs(local.x)))*(1.0-smoothstep(0.05,0.23,abs(local.y))),(1.0-smoothstep(0.015,0.045,abs(local.y)))*(1.0-smoothstep(0.05,0.23,abs(local.x))))*(0.5+0.5*sin(t*5.0+hash(id)*6.283));}return mix(c,color,m*step(0.47,hash(id+8.0)));}
        void main(){
          vec2 uv=vUv;vec4 original=sampleAt(uv);vec3 c=original.rgb;
          float t=uParams.y;float p=clamp(t/max(0.05,uParams.z),0.0,1.0);
          ${bodies.getValue(kind)}
          gl_FragColor=vec4(mix(original.rgb,clamp(c,0.0,1.0),uParams.x),original.a);
        }
    """.trimIndent()
}

@UnstableApi
internal class CatalogVideoEffect(private val effect: AndroidClipEffect, private val start: Double, private val speed: Double,private val timeMap:ClipTimeMap?=null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): BaseGlShaderProgram =
        object : BaseGlShaderProgram(useHdr, 1) {
            private val program=GlProgram(
                "attribute vec4 aPosition; varying vec2 vUv; void main(){gl_Position=aPosition;vUv=aPosition.xy*0.5+0.5;}",
                CatalogEffectShader.fragment(effect.kind)
            ).apply { setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE) }
            override fun configure(inputWidth:Int,inputHeight:Int): Size {
                program.setFloatsUniform("uSize",floatArrayOf(inputWidth.toFloat(),inputHeight.toFloat()))
                return Size(inputWidth,inputHeight)
            }
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long) {
                try {
                    val source=timeMap?.sourceAt(presentationTimeUs/1_000_000.0) ?: (start+presentationTimeUs/1_000_000.0*speed)
                    val amount=if(effect.activeAt(source)) effect.amount else 0f
                    program.use()
                    program.setSamplerTexIdUniform("uTex",inputTexId,0)
                    program.setFloatsUniform("uParams",floatArrayOf(amount,effect.effectTime(source,speed).toFloat(),
                        ((effect.sourceEnd-effect.sourceStart)/speed.coerceIn(.25,10.0)).toFloat(),0f))
                    program.bindAttributesAndUniforms()
                    GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4)
                    GlUtil.checkGlError()
                } catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{program.delete()}finally{super.release()}}
        }
}
