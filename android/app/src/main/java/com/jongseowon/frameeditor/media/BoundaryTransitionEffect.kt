package com.jongseowon.frameeditor.media
import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.AndroidTransitionCatalog
import com.jongseowon.frameeditor.model.TransitionWindow

/** 단일 GPU 패스에서 경계의 양쪽 영상에 대응하는 변형/색/마스크를 적용한다. */
@UnstableApi
internal class BoundaryTransitionEffect(private val windows:List<TransitionWindow>):GlEffect{
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram=object:BaseGlShaderProgram(useHdr,1){
        private val program=GlProgram("attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*.5+.5;}",
            """
precision highp float;
varying vec2 uv;
uniform sampler2D tex;
uniform vec2 size;
uniform vec4 state;
vec4 source(vec2 v){return texture2D(tex,clamp(v,0.0,1.0));}
bool inside(vec2 v){return v.x>=0.0&&v.y>=0.0&&v.x<=1.0&&v.y<=1.0;}
vec2 transform(vec2 v,float scale,float angle){
 vec2 p=(v-.5)*size;float c=cos(angle),s=sin(angle);
 return (mat2(c,-s,s,c)*p/scale)/size+.5;
}
void main(){
 int id=int(state.x);float p=clamp(state.y,0.0,1.0);
 bool incoming=state.z>.5;bool overlay=state.w>.5;
 if(id<0){gl_FragColor=overlay?vec4(0.0):source(uv);return;}
 float t=p*p*(3.0-2.0*p),peak=sin(p*3.14159265359);
 float m=t;vec2 pos=uv;vec2 d=vec2(0.0);float tone=0.0;vec3 light=vec3(1.0);
 if(id>=6&&id<=18){
  int dir=id<=10?id-6:(id<=14?id-11:id-15);
  if(dir==0)d=vec2(-1.0,0.0);else if(dir==1)d=vec2(1.0,0.0);else if(dir==2)d=vec2(0.0,1.0);else if(dir==3)d=vec2(0.0,-1.0);else d=vec2(-1.0,1.0);
  vec2 old=uv-d*t,newp=uv+d*(1.0-t);
  if(id<=10){m=inside(newp)?1.0:0.0;pos=incoming?newp:old;}
  else if(id<=14){m=inside(newp)?1.0:0.0;pos=incoming?newp:uv;}
  else{m=inside(old)?0.0:1.0;pos=incoming?uv:old;}
  if(!inside(pos))pos=uv;
 }else if(id==19)m=step(uv.x,t);
 else if(id==20)m=step(1.0-uv.x,t);
 else if(id==21)m=step(uv.y,t);
 else if(id==22)m=step(1.0-uv.y,t);
 else if(id==23)m=1.0-smoothstep(t-.07,t+.07,uv.x);
 else if(id==24)m=1.0-smoothstep(t-.007,t+.007,(uv.x*size.x+uv.y*size.y)/(size.x+size.y));
 else if(id==25)m=step(abs(uv.x-.5)*2.0,t);
 else if(id==26)m=step(abs(uv.y-.5)*2.0,t);
 else if(id==27)m=step(fract(uv.x*10.0),t);
 else if(id==28)m=step(fract(uv.y*10.0),t);
 else if(id==29){vec2 grid=uv*vec2(6.0,4.0);float v=clamp(t*1.4-mod(floor(grid.x)+floor(grid.y),2.0)*.4,0.0,1.0);m=step(max(fract(grid.x),fract(grid.y)),v);}
 else if(id==30||id==31){float r=length((uv-.5)*size)/length(size*.5);float edge=2.0/min(size.x,size.y);m=id==30?1.0-smoothstep(t-edge,t+edge,r):smoothstep(1.0-t-edge,1.0-t+edge,r);}
 else if(id==32)m=step(dot(abs(uv-.5),size)/((size.x+size.y)*.5),t);
 else if(id==33)m=step(max(abs(uv.x-.5),abs(uv.y-.5))*2.0,t);
 else if(id>=34&&id<=39){
  float sc=1.0,angle=0.0;
  if(id==34)sc=incoming?.65+.35*t:1.0+.35*t;
  else if(id==35)sc=incoming?1.0+.55*(1.0-t):1.0-.28*t;
  else if(id==36)sc=incoming?1.0+.8*(1.0-t):1.0+.8*t;
  else{sc=1.0+.6*peak;float signv=id==38?-1.0:1.0;float a=id==39?3.14159265:1.57079633;angle=incoming?-signv*a*(1.0-t):signv*a*t;}
  pos=transform(uv,sc,angle);if(!inside(pos))pos=uv;
 }
 if(id>=1&&id<=3){light=id==1?vec3(0.0):id==2?vec3(1.0):vec3(.5);m=step(.5,p);tone=incoming?(1.0-p)*2.0:p*2.0;tone=clamp(tone,0.0,1.0);}
 if(id==4)tone=pow(peak,10.0);
 if(id==5)tone=peak*.55;
 if(id==47){light=vec3(1.0,.68,.28);tone=pow(peak,3.0)*.72;}
 float radius=max(1.0,min(size.x,size.y)*.075*peak);
 if(id==43){vec2 cell=vec2(1.0+radius)/size;pos=(floor(uv/cell)+.5)*cell;}
 if(id==46){vec2 v=(uv-.5)*size;float r=length(v)/(length(size)*.6);pos=.5+v*(1.0-.7*peak*pow(max(0.0,1.0-r),2.0))/size;}
 if(id==44||id==45){pos=transform(uv,1.0+.14*peak,0.0)-vec2(sin(p*3.14159265*19.0)*.045,cos(p*3.14159265*15.0)*.025)*peak;}
 vec4 color=source(pos);
 if(id>=40&&id<=42){
  vec4 total=vec4(0.0);float weights=0.0;
  for(int y=-2;y<=2;y++)for(int x=-2;x<=2;x++){
   vec2 delta=vec2(float(x),float(y));
   if(id==41)delta.y=0.0;else if(id==42)delta.x=0.0;
   float w=exp(-dot(vec2(float(x),float(y)),vec2(float(x),float(y)))*.5);
   total+=source(pos+delta*radius/size*.5)*w;weights+=w;
  }color=total/weights;
 }
 if(id==44){float red=source(pos-vec2(radius*.5/size.x,0.0)).r;color.r=mix(color.r,red,peak*.75);}
 color.rgb=mix(color.rgb,light*color.a,tone);
 float alpha=overlay?(incoming?m:1.0-m):1.0;
 if(p<=0.0||p>=1.0){color=source(uv);}
 if(p<=0.0)alpha=overlay?(incoming?0.0:1.0):1.0;
 if(p>=1.0)alpha=overlay?(incoming?1.0:0.0):1.0;
 // Media3 DefaultCompositorGlProgram uses straight source alpha; avoid multiplying RGB twice.
 gl_FragColor=alpha<=0.0?vec4(0.0):vec4(color.rgb,color.a*alpha);
}
""".trimIndent()).apply{
            setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth:Int,inputHeight:Int):Size{
            program.setFloatsUniform("size",floatArrayOf(inputWidth.toFloat(),inputHeight.toFloat()))
            return Size(inputWidth,inputHeight)
        }
        override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
            try{
                val time=presentationTimeUs/1_000_000.0
                val w=windows.firstOrNull{it.active(time)}
                program.use();program.setSamplerTexIdUniform("tex",inputTexId,0)
                program.setFloatsUniform("state",floatArrayOf(w?.let{AndroidTransitionCatalog.ids.indexOf(it.timing.kind).toFloat()}?:-1f,w?.progress(time)?.toFloat()?:0f,
                    if(w?.incoming==true)1f else 0f,if(w?.overlay==true||w==null&&windows.any{it.overlay})1f else 0f))
                program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
            }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
        }
        override fun release(){try{program.delete()}finally{super.release()}}
    }
}
