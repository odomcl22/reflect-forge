// A thin cut through the sunlit surface of the sea. The renderer owns
// neither a clock nor a bitmap. All positions are in composer CSS pixels.
function forgeSummer({w,h,theme,random}) {
  const {sin,cos,exp,abs,min,max,PI}=Math
  const paper=theme==='paper', scale=min(1,w/440), reach=min(w*.28,h*2.05)
  const sun=w*.648, amber=paper?'240,156,39':'255,211,135'
  const blue=paper?'9,145,168':theme==='ocean'?'94,204,255':'94,225,223'
  const mint=paper?'8,114,139':'182,249,250'
  const rgba=(rgb,a)=>'rgba('+rgb+','+a+')'
  const rays=Array.from({length:13},()=>({
    x:(random()-.51)*reach*.7, width:2+random()**2*11,
    length:.42+random()*.54, phase:random()*PI*2
  }))
  const glints=Array.from({length:Math.ceil(w/9)},(_,i)=>({
    x:i%2 ? 15+random()*(w-30) : sun+(random()+random()-1)*reach,
    phase:random()*PI*2, length:1.4+random()**2*10*scale,
    speed:.65+random()*.86, depth:random()**2*7
  }))
  const dust=Array.from({length:18},()=>({
    x:(random()-.5)*reach, phase:random()*PI*2, speed:.015+random()*.03
  }))
  const samples=Math.ceil((w-14)/2.25)
  const heights=new Float32Array(samples+1)
  const stride=(w-14)/samples
  let palette
  function colors(c) {
    function light(rgb) {
      const g=c.createRadialGradient(0,0,0,0,0,1)
      for(const [p,a] of [[0,1],[.25,.75],[.6,.22],[1,0]])g.addColorStop(p,rgba(rgb,a))
      return g
    }
    const water=c.createLinearGradient(0,h-6,0,h+14)
    water.addColorStop(0,rgba(blue,.78))
    water.addColorStop(.25,rgba(blue,paper ? .55 : .37))
    water.addColorStop(.48,rgba(blue,paper ? .28 : .15))
    water.addColorStop(.76,rgba(blue,.05))
    water.addColorStop(1,rgba(blue,0))
    const rim=c.createLinearGradient(7,0,w-7,0)
    for(const [p,color] of [[0,rgba(mint,0)],[.06,rgba(mint,.47)],[.48,rgba(mint,.72)],
      [.65,'#fffcdb'],[.76,rgba(mint,.76)],[.96,rgba(mint,.45)],[1,rgba(mint,0)]])rim.addColorStop(p,color)
    const shimmer=c.createLinearGradient(0,h-2,0,h+13)
    shimmer.addColorStop(0,'rgba(255,255,220,.5)')
    shimmer.addColorStop(.45,'rgba(177,250,255,.28)')
    shimmer.addColorStop(1,'rgba(114,231,243,0)')
    return {water,rim,shimmer,warm:light(amber),white:light('255,255,224'),aqua:light(blue)}
  }
  return function paintSummer(c,t=0,pulse=0,at=sun) {
    if(!palette)palette=colors(c)
    const {water,rim,shimmer,warm,white,aqua}=palette
    const center=sun+sin(t*.39)*reach*.047, lean=.42+sin(t*.24)*.04
    const radius=(1-pulse)*min(w*.44,154)
    function glow(x,y,rx,ry,color,opacity,slope=0) {
      c.save()
      c.transform(rx,0,-slope*ry,ry,x,y)
      c.globalAlpha=opacity
      c.fillStyle=color
      c.fillRect(-1,-1,2,2)
      c.restore()
    }
    c.save()
    // A broad scattering lobe and narrow drifting rays share a slanted axis.
    glow(center,h*.57,reach*.95,h*.56,warm,paper ? .23 : .095,lean)
    glow(center,h*.57,reach*.33,h*.55,warm,paper ? .22 : .12,lean)
    for(const r of rays) {
      const y=h*r.length*.5, drift=sin(t*.29+r.phase)
      glow(center+r.x+drift*2,h-y,r.width*scale,y,warm,.048+.03*drift,lean+r.x*.002)
    }
    c.fillStyle=rgba(amber,.82)
    for(const p of dust) {
      const u=(p.phase+t*p.speed)%1
      c.globalAlpha=.57*sin(PI*u)**2
      c.fillRect(center+p.x+u*h*lean*.88+3*sin(p.phase+t*.5),h-u*h*.88-3,.86,.86)
    }
    c.globalAlpha=1
    // Two travelling wave trains, capillary detail and a fading impulse.
    // Reuse the height field for the rim, the inner reflections and the glints.
    for(let i=0;i<=samples;i++) {
      const x=7+i*stride, edge=max(0,1-min(x,w-x)/22)
      const d=abs(x-at)-radius
      const ripple=pulse>0 ? pulse*2.85*exp(-d*d/850)*cos(d*.23) : 0
      heights[i]=h-2+edge**2*15-scale*(
        1.52*sin(.041*x-t*.93)+.79*sin(.083*x+t*1.21)+.31*cos(.154*x-1.72*t)+.14*sin(.36*x+1.8*t)
      )-ripple
    }
    const surface=x=>heights[min(samples,max(0,Math.round((x-7)/stride)))]
    const crest=surface(center)
    glow(center,crest,reach*1.12,min(h*.23,h+14-crest),warm,.3)
    glow(center,crest,reach*.62,7,white,.57)
    c.beginPath()
    for(let i=0;i<=samples;i++)c.lineTo(7+i*stride,heights[i])
    c.strokeStyle=rim
    c.lineWidth=1.16
    c.stroke()
    c.lineTo(w-7,h+14)
    c.lineTo(7,h+14)
    c.closePath()
    c.fillStyle=water
    c.fill()
    c.save()
    c.clip()
    glow(center,crest,reach*.59,h+14-crest,warm,.46)
    glow(center,crest,reach*.23,h+14-crest,white,.53)
    // Intersecting caustics below the wave. The depth gradient fades their ends.
    c.strokeStyle=shimmer
    c.beginPath()
    for(let i=-6;i<=6;i++) {
      const x=center+reach*(i*.094+.028*sin(t*.89+i))
      const dx=sin(i*1.2+t*1.3)*8-4
      c.moveTo(x,surface(x)-1)
      c.quadraticCurveTo(x+dx,h+5,x+dx*.5-4,h+13)
    }
    c.lineWidth=.85
    c.stroke()
    c.restore()
    c.lineCap='round'
    for(const p of glints) {
      const phase=p.phase+p.speed*t, x=p.x+3.7*sin(phase)
      if(x<13||x>w-14)continue
      const y=surface(x)+p.depth, flash=(.5+.5*cos(phase*2))**3
      const length=p.length*(.12+flash*.82)
      c.globalAlpha=(1-p.depth*.084)*(.13+flash*.83)
      c.strokeStyle=abs(x-center)<reach*.46?'#fffce0':'#ceffff'
      c.lineWidth=.72+flash*.48
      c.beginPath()
      c.moveTo(x-length*.5,y)
      c.lineTo(x+length*.5,surface(x+length*.5)+p.depth)
      c.stroke()
    }
    c.globalAlpha=1
    glow(center,crest,reach*.33,2.4,white,.9)
    glow(center,crest,3,9,white,.48+.22*sin(t*1.18))
    if(pulse>0)glow(at,surface(at),28,min(10,h+14-surface(at)),aqua,pulse*.6)
    c.restore()
  }
}
