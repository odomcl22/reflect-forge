'use strict'

// Cache the irregular shelf, then raise it gradually as the snowfall continues.
function forgeWinter({w,h,theme,random,strength=.66,breeze=.14}) {
  const tau=Math.PI*2,light=theme==='paper',depth=Math.min(1,h/66)
  const shelf=document.createElement('canvas')
  shelf.width=w*2;shelf.height=(h+14)*2
  const c=shelf.getContext('2d')
  c.scale(2,2)
  const root=x=>Math.max(0,Math.min(1,(Math.min(x,w-x)-6)/22))**0.55
  const bank=x=>{
    const roll=5*Math.exp(-(((x/w-.12)/.063)**2))+3.2*Math.exp(-(((x/w-.87)/.095)**2))
    return h+2-root(x)*(3.5+depth*(3+roll+1.15*Math.cos(x/25)+1.52*Math.sin(x/57)+.55*Math.cos(x/9)+.27*Math.sin(x/3.8)+.18*Math.cos(x*1.33)))
  }
  const curve=new Path2D()
  curve.moveTo(6,h+2)
  for(let x=6;x<=w-6;x+=.5)curve.lineTo(x,bank(x))
  for(let x=w-6;x>=6;x-=1)curve.lineTo(x,h+2.1+Math.cos(x/5)*.45+.25*Math.cos(x/8.2))
  curve.closePath()
  const snow=c.createLinearGradient(0,h-12,0,h+3)
  snow.addColorStop(0,light?'#e5f1fc':'#f6fbff')
  snow.addColorStop(.55,light?'#c9e0f2':'#d2e3ef')
  snow.addColorStop(1,light?'#94b2cc':'#819ab4')
  c.fillStyle=snow;c.fill(curve)
  c.save();c.clip(curve)
  for(let i=0;i<w*3;i++) {
    const x=6+random()*(w-12),y=bank(x),r=.2+1.25*random()**4
    c.fillStyle=random()<.24?'#718da731':'#ffffff61'
    c.fillRect(x,y+(h+2-y)*random(),r,r*.75)
  }
  c.restore()
  c.beginPath()
  for(let x=6;x<=w-6;x+=.5)c.lineTo(x,bank(x))
  c.lineWidth=1;c.strokeStyle=light?'#92b5d499':'#ffffffd6';c.stroke()
  // Short tapered frost crystals at the two ends of the ledge.
  for(let i=0;i<w*.2;i++){
    const x=16+random()*(w-32),r=(.65+random()**5*2.1)*depth
    const y=h+1, length=(1+random()**4*8)*(.4+.65*Math.cos(x/w*tau)**2)
    c.beginPath();c.moveTo(x-r,y);c.lineTo(x+.3,y+length);c.lineTo(x+r,y)
    c.fillStyle=light?'#86abc687':'#b6e2fa72';c.fill()
  }
  const flakes=Array.from({length:Math.max(12,Math.round(w*h/485))},()=>{
    const size=random()**3
    return {x:random()*w,y:random(),phase:tau*random(),speed:(7+size*15)*(.8+.35*random()),r:.33+1.12*size,glint:random()<.08}
  })
  const stars=Array.from({length:Math.ceil(w/40)},()=>({x:16+random()*(w-32),p:random()*tau}))
  function star(ctx,x,y,r){
    ctx.beginPath()
    ctx.moveTo(x-r,y);ctx.quadraticCurveTo(x,y,x,y-r*1.4)
    ctx.quadraticCurveTo(x,y,x+r,y);ctx.quadraticCurveTo(x,y,x,y+r*1.4)
    ctx.quadraticCurveTo(x,y,x-r,y);ctx.fill()
  }
  return (ctx,t,pulse,at)=>{
    ctx.save()
    // Anchor the underside to the field. Growth saturates and never covers text.
    const settled=1-Math.exp(-Math.max(0,t)*(.026+.04*strength))
    const scale=.48+settled*(.94+.5*strength)
    const surface=x=>h+2+(bank(x)-h-2)*scale
    ctx.save()
    ctx.translate(0,h+2);ctx.scale(1,scale);ctx.translate(0,-h-2)
    ctx.drawImage(shelf,0,0,w,h+14)
    ctx.restore()
    ctx.fillStyle=light?'#426e97':'#eefaff'
    for(const f of flakes){
      const y=(f.y*h+t*f.speed)%h
      const x=(f.x+w+13*Math.sin(t*.78+f.phase)+3*Math.sin(t*1.7+f.phase)+t*(1.3+9*breeze))%w
      const opacity=Math.min(1,y/10,(surface(x)-y+2)/5,x/12,(w-x)/12)
      if(opacity<=0)continue
      ctx.globalAlpha=opacity*(.44+.23*Math.sin(t*1.3+f.phase)+.17*f.r)
      if(f.glint)star(ctx,x,y,f.r*1.8+.55)
      else {ctx.beginPath();ctx.arc(x,y,f.r,0,tau);ctx.fill()}
    }
    ctx.fillStyle=light?'#ffffff':'#f5ffff'
    for(const s of stars){
      const shine=Math.max(0,Math.cos(t*1.55+s.p))**14
      if(shine<.05)continue
      ctx.globalAlpha=shine
      star(ctx,s.x,surface(s.x)+.2,3.3*shine)
    }
    if(pulse>.001){
      const p=1-pulse
      for(let i=0;i<12;i++){
        const dx=Math.sin(i*15.3)*p*35,x=at+dx
        const y=surface(x)-p*(1-p)*(20+(i%5)*6)
        ctx.globalAlpha=pulse*.92;star(ctx,x,y,.7+(i%3)*.5)
      }
    }
    ctx.restore()
  }
}
