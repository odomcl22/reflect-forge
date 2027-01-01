'use strict'

// Every element is a function of time and a seed. No particles, listeners or
// images accumulate as the weather continues. Distances are in CSS points.
const ForgeWeatherArt=(()=>{
  const tau=Math.PI*2
  const clamp=n=>Math.min(1,Math.max(0,n))
  const wrap=(n,d)=>((n%d)+d)%d
  const array=(n,make)=>Array.from({length:Math.ceil(n)},make)
  const palette=theme=>theme==='paper'?
    {water:'#347ea5',ice:'#5c94bc',gleam:'#276983',air:'#337884',leaf:'#307c70'}:
    {water:'#77c9ef',ice:'#cee9ff',gleam:'#dcfbff',air:'#96d9ed',leaf:'#a7f2d2'}
  function line(c,x,y,u,v,width){
    c.lineWidth=width;c.beginPath();c.moveTo(x,y);c.lineTo(u,v);c.stroke()
  }
  function ring(c,x,y,rx,ry,width=1){
    c.lineWidth=width;c.beginPath();c.ellipse(x,y,rx,ry,0,0,tau);c.stroke()
  }
  // An expanding elliptical wave and five droplets travelling on parabolas.
  function splash(c,p,x,y,k,color,alpha){
    if(p<0||p>=1)return
    c.strokeStyle=color;c.fillStyle=color
    c.globalAlpha=alpha*(1-p)**1.6
    ring(c,x,y,k*(2+p*25),.65+p*2.2,.65+k*.42)
    if(p>.24)ring(c,x,y,k*(p-.24)*18,.3+p, .65)
    for(let i=0;i<5;i++){
      const u=p*(1.32+(i%3)*.28)
      if(u>1)continue
      const side=i%2?1:-1
      const dx=side*k*(4+2.7*i),rise=(i===0?16:6+1.9*i)*k
      const px=x+dx*u,py=y-4*rise*u*(1-u)
      c.globalAlpha=alpha*(1-u*u)
      c.beginPath();c.ellipse(px,py,.55*k+.24,k*(.9+Math.abs(.5-u)),side*u,0,tau);c.fill()
    }
  }
  function rain({w,h,theme,random,strength=.62,breeze=.32}){
    const colors=palette(theme),light=theme==='paper'
    const drops=array(Math.max(10,w*(.025+.045*strength)),()=>({
      x:15+random()*(w-30),p:random(),k:.45+random()*.72,
      duration:.79+random()*.62,delay:.32+random()*.3
    }))
    const sheen=array(w/24,()=>({x:8+random()*(w-16),r:random()*13,t:random()*tau}))
    return (c,t,pulse,at)=>{
      c.save();c.lineCap='round'
      const surface=x=>h-1+.76*Math.sin(x/34+t*1.7)+.45*Math.sin(x/9-t*4)+.22*Math.cos(x/2+t*3)
      const film=c.createLinearGradient(0,h-3,0,h+6)
      film.addColorStop(0,light?'#75a6c2':'#c3edff')
      film.addColorStop(.42,light?'#9bcce7':'#4ea6d9')
      film.addColorStop(1,light?'#6492b500':'#569ec400')
      c.beginPath()
      for(let x=9;x<w-8;x+=2)c.lineTo(x,surface(x))
      c.lineTo(w-10,h+6);c.lineTo(10,h+6);c.closePath()
      c.globalAlpha=.72;c.fillStyle=film;c.fill()
      c.strokeStyle=colors.gleam
      for(const a of sheen){
        c.globalAlpha=.2+.36*(1+Math.sin(t*3+a.t))
        const x=a.x+Math.cos(a.t+t)*4
        line(c,x,surface(x),x+a.r,surface(x+a.r),.84)
      }
      for(const a of drops){
        const p=wrap(t/a.duration+a.p,1),y=surface(a.x)
        if(p<a.delay){
          const v=p/a.delay,dy=(1-v)*h
          const x=a.x+dy*(.08+.32*breeze)
          c.strokeStyle=colors.water;c.globalAlpha=clamp(v*5)*(.23+.54*a.k)
          const len=(5+9*a.k)*Math.min(1,v*3)
          line(c,x,y-dy,x+len*(.08+.32*breeze),y-dy-len,a.k)
          c.fillStyle=colors.gleam;c.beginPath();c.arc(x,y-dy,.8*a.k,0,tau);c.fill()
        }else splash(c,(p-a.delay)/(1-a.delay),a.x,y,a.k,colors.gleam,.86)
      }
      if(pulse>0)splash(c,1-pulse,at,surface(at),1.58,colors.ice,1)
      c.restore()
    }
  }
  // A wave of air with a tapering tail and a curl at the leading edge.
  function gust(c,x,y,len,k,p,colors,alpha){
    c.save();c.translate(x,y);c.scale(k,k)
    const bend=4*Math.sin(p),curl=6+2*Math.cos(p)
    const gradient=c.createLinearGradient(-len,0,10,0)
    gradient.addColorStop(0,colors.air+'00');gradient.addColorStop(.56,colors.air)
    gradient.addColorStop(1,colors.gleam)
    c.strokeStyle=gradient;c.lineCap='round';c.globalAlpha=alpha;c.lineWidth=1.35
    c.beginPath();c.moveTo(-len,bend-2)
    c.bezierCurveTo(-len*.72,-12+bend,-len*.41,9-bend,-len*.22,2)
    c.quadraticCurveTo(-len*.09,-1,0,0)
    c.bezierCurveTo(curl*1.55,1,curl*1.4,-curl*1.85,0,-curl*1.46)
    c.bezierCurveTo(-curl*.67,-curl*1.23,-curl*.58,-curl*.48,0,-curl*.59);c.stroke()
    c.globalAlpha=alpha*.58;c.lineWidth=.88
    c.beginPath();c.moveTo(-len+9,bend+3)
    c.bezierCurveTo(-len*.66,bend-8,-len*.45,15-bend,-len*.22,7)
    c.quadraticCurveTo(-len*.09,3,8,5);c.stroke()
    c.restore()
  }
  function wing(c,x,y,t,k,colors,alpha){
    c.save();c.translate(x,y);c.rotate(.76*Math.sin(t)+t*.36);c.scale(k,k)
    c.globalAlpha=alpha;c.fillStyle=colors.leaf
    c.beginPath();c.moveTo(-5,1);c.quadraticCurveTo(-3,-4,5,-1)
    c.quadraticCurveTo(2,3,-5,1);c.fill()
    c.strokeStyle=colors.gleam;line(c,-6,2,2,-.45,.66)
    c.restore()
  }
  function wind({w,h,theme,random,strength=.65}){
    const colors=palette(theme)
    const ribbons=array(Math.max(3,w/146),(_,i)=>({x:i*150+random()*44,p:random()*tau,k:.66+random()*.45,v:62+random()*56}))
    const petals=array(w/54,()=>({x:random()*w,p:random()*tau,k:.36+random()*.66,v:42+random()*90}))
    return (c,t,pulse,at)=>{
      c.save();const age=t*(.78+strength*.65)
      for(const a of ribbons){
        const x=wrap(a.x+age*a.v,w+155),dy=age*2+a.p
        const y=h*.62+Math.sin(dy)*h*.15
        gust(c,x,y,104+17*Math.cos(a.p),a.k,dy,colors,.64)
      }
      for(const a of petals){
        const p=age*2.6+a.p,x=wrap(a.x+age*a.v,w)
        wing(c,x,h*.59+Math.cos(p)*h*.27,p,a.k,colors,.72)
      }
      if(pulse>0)gust(c,at+(1-pulse)*82,h*.65-10*(1-pulse),70,.9,t,colors,pulse)
      c.restore()
    }
  }
  function clear({w,h,theme,random}){
    const colors=palette(theme),motes=array(w/24,()=>({x:random()*w,p:random()*tau}))
    return (c,t,pulse,at)=>{
      c.save();c.fillStyle=colors.leaf
      for(const a of motes){
        const x=wrap(a.x+t*1.8,w),y=h*(.62+.26*Math.sin(t*.48+a.p))
        const k=Math.max(0,1-Math.abs(at-x)/80)*pulse
        c.globalAlpha=.32+.16*Math.sin(a.p+t)+k*.46
        c.beginPath();c.arc(x,y,1+k,0,tau);c.fill()
      }
      c.restore()
    }
  }
  // The full background has an independent pixel budget even on Retina.
  // Reserve a text-safe column for messages and a quiet area for the title.
  function sky(canvas,{w,h,scene,theme,random,quiet,strength=.62,breeze=.36}){
    const scale=Math.min(1.25,window.devicePixelRatio||1,Math.sqrt(1100000/(w*h)))
    canvas.width=Math.floor(w*scale);canvas.height=Math.floor(h*scale)
    const c=canvas.getContext('2d')
    if(!c)return null
    c.setTransform(canvas.width/w,0,0,canvas.height/h,0,0)
    if(quiet){
      c.beginPath();c.rect(0,0,w,h);c.rect(...quiet);c.clip('evenodd')
    }
    const colors=palette(theme),snow=scene==='winter',rainy=scene==='rain'
    const count=Math.min(228,w*h/4600*(.58+strength*.72))
    const particles=array(scene==='wind'?Math.min(28,count/7):count,()=>{
      const k=random()**2
      return {x:random()*w,y:random()*h,p:random()*tau,k,v:(.65+random()*.52)*(.9+k*.8)}
    })
    const pools=array(Math.min(26,w/50),()=>({x:random()*w,y:h*(.8+.19*random()),p:random(),k:.65+random()*.56}))
    const slope=.06+.22*breeze
    return t=>{
      c.clearRect(0,0,w,h)
      c.fillStyle=colors.ice;c.strokeStyle=colors.water;c.lineCap='round'
      for(const f of particles){
        if(snow){
          const x=wrap(f.x+11*Math.sin(t*.81+f.p)+t*(5+breeze*19),w)
          const y=wrap(f.y+t*f.v*24,h),r=.66+f.k*1.52
          c.globalAlpha=(.29+f.k*.41)*clamp(y/14)*clamp((h-y)/15)
          c.beginPath();c.ellipse(x,y,r,r*.79,f.p+t*.65,0,tau);c.fill()
        }else if(rainy){
          const travel=t*(191+strength*109)*f.v
          const x=wrap(f.x-slope*travel,w),y=wrap(f.y+travel,h),len=7+f.k*12
          c.globalAlpha=.17+.31*f.k
          line(c,x,y,x+slope*len,y-len,.68+f.k*.74)
        }else{
          const x=wrap(f.x+t*(58+strength*78)*f.v,w+200)-12
          const y=f.y+Math.sin(f.p+t)*17
          if(f.k>.32)gust(c,x,y,123,.6+f.k*.63,t+f.p,colors,.22+.12*f.k)
          else wing(c,x,y,t*2.2+f.p,.84+f.k,colors,.61)
        }
      }
      if(rainy){
        for(const a of pools){
          const p=wrap(a.p+t*.72,1)
          if(p<.6)splash(c,p/.6,a.x,a.y,a.k,colors.water,.52)
        }
      }
    }
  }
  return {rain,wind,clear,sky}
})()
