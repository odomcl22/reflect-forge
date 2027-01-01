'use strict'

// An uneven windrow rests along the prompt. Cache the fallen leaves once,
// then animate only the loose leaves and a little airborne chaff.
function forgeAutumn({w,h,theme,random}) {
  if(!(w>=60 && h>=8))return ()=>{}
  const tau=Math.PI*2, sin=Math.sin, cos=Math.cos, paper=theme==='paper'
  const scale=Math.min(1,h/64,Math.sqrt(w/500)), span=w-46
  const colors=paper
    ? ['#a33021','#d85327','#c8791b','#e9971b','#a8402f','#cf4e35','#be6418']
    : ['#d34c33','#fa8150','#e69438','#ffc75d','#b63a32','#f56744','#f3a044']
  const pick=()=>colors[Math.floor(random()*colors.length)]
  const bell=(x,r)=>Math.exp(-x*x/(r*r))
  function depth(u) {
    const height=2*bell(u-.035,.029)+8*bell(u-.16,.082)+5*bell(u-.226,.038)+
      3*bell(u-.346,.043)+5*bell(u-.586,.06)+16*bell(u-.744,.128)+
      8*bell(u-.887,.043)+4*bell(u-.962,.039)
    return height*scale*(1+.085*sin(u*106)+.09*sin(u*61))
  }

  // Half silhouettes, drawn from the tip down to the petiole. A slight
  // difference in the two faces gives each blade a crease in the light.
  const maple=[.24,-.55,.42,-.64,.31,-.12,.72,-.44,.73,-.22,1,-.19,.83,.08,.92,.2,.46,.44,.56,.66,.05,.55,0,.72]
  const birch=[.21,-.61,.23,-.7,.4,-.28,.48,-.35,.52,.14,.59,.08,.47,.44,.49,.5,.26,.69,0,.8]
  function blade(c,leaf,x,y,angle,fold,alpha) {
    const {size,color,shape}=leaf
    c.save()
    c.translate(x,y)
    c.rotate(angle)
    c.scale(fold*size,size)
    c.globalAlpha=alpha
    c.strokeStyle=paper?'#864022':'#db8e55'
    c.lineWidth=.085
    c.beginPath()
    c.moveTo(0,.49)
    c.quadraticCurveTo(.04,.82,-.12,1.12)
    c.stroke()
    c.beginPath()
    c.moveTo(0,-1)
    for(let i=0;i<shape.length;i+=2)c.lineTo(shape[i],shape[i+1])
    for(let i=shape.length-2;i>=0;i-=2)c.lineTo(-shape[i],shape[i+1])
    c.closePath()
    c.fillStyle=color
    c.fill()
    c.beginPath()
    c.moveTo(0,-1)
    for(let i=0;i<shape.length;i+=2)c.lineTo(shape[i],shape[i+1])
    c.closePath()
    c.fillStyle='#731f20'
    c.globalAlpha=alpha*.38
    c.fill()
    if(size>3) {
      c.beginPath()
      c.moveTo(0,.61);c.lineTo(0,-.76)
      const extent=shape===maple ? .75 : .39
      for(const side of [-1,1]) {
        c.moveTo(0,.37);c.lineTo(side*extent,-.08)
        c.moveTo(0,.49);c.lineTo(side*extent*.58,.44)
      }
      c.strokeStyle='#ffe5a4'
      c.globalAlpha=alpha*.72
      c.lineWidth=.065
      c.stroke()
    }
    c.restore()
  }
  function leaf(size) {
    return {size:size*scale,color:pick(),shape:random()<.65?maple:birch}
  }
  const fallen=[], loose=[], air=[], dust=[]
  for(let layer=0;layer<3;layer++) {
    for(let x=23;x<w-23;x+=(2.4+random()*4.8)*scale) {
      const d=depth((x-23)/span)
      if(random()>d/(3.6*scale))continue
      const l=leaf(3+random()*3.8)
      const angle=(random()-.5)*tau
      const y=h-1-d*(.26*(2-layer)+random()*.53)
      const fold=.4+random()*.6
      const item={...l,x,y,angle,fold,alpha:.65+.16*layer}
      if(layer===2&&random()<.19)loose.push(item)
      else fallen.push(item)
    }
  }
  const count=Math.ceil(w/94)
  for(let i=0;i<count;i++) {
    air.push({...leaf(3.3+random()*3.8),x:23+span*(i+.25+random()*.5)/count,
      offset:(.19+i*.618+random()*.12)%1,rate:.097+random()*.076,phase:random()*tau})
  }
  for(let i=0;i<w/13;i++) {
    dust.push({x:19+(w-38)*random(),offset:random(),phase:random()*tau,r:.3+random()*.7,color:pick()})
  }
  function bank(c) {
    for(const l of fallen)blade(c,l,l.x,l.y,l.angle,l.fold,l.alpha)
  }
  // A narrow, detached retina strip avoids re-tessellating the entire pile.
  const band=Math.ceil(30*scale)+8
  const strip=document.createElement('canvas')
  strip.width=Math.ceil(w*2);strip.height=band*2
  const brush=strip.getContext('2d')
  brush.scale(2,2)
  brush.translate(0,band-h-8)
  bank(brush)
  return function drawAutumn(c,t,pulse=0,at=w/2) {
    c.save()
    for(const speck of dust) {
      const u=(speck.offset+t*.12)%1, sway=sin(t*1.3+speck.phase)
      c.globalAlpha=(.24+.18*sway)*sin(Math.PI*u)
      c.fillStyle=speck.color
      c.beginPath()
      c.arc(speck.x+8*sway,h*(1-u*u),speck.r*scale,0,tau)
      c.fill()
    }
    c.globalAlpha=1
    c.drawImage(strip,0,h+8-band,strip.width/2,band)
    for(const l of loose) {
      const gust=pulse*bell(l.x-at,90)
      const lift=gust*(1-gust)*scale
      const x=Math.min(w-21,l.x+18*lift)
      blade(c,l,x,l.y-39*lift,l.angle+lift*4,l.fold,l.alpha)
    }
    for(const l of air) {
      const u=(l.offset+t*l.rate)%1, phase=t*1.82+l.phase
      const gust=pulse*bell(l.x-at,125)
      const x=Math.max(21,Math.min(w-21,l.x+scale*(17*sin(phase)+9*cos(phase*.53)+15*gust)))
      const y=7+(h-10)*u+scale*(2*sin(phase*2)-5*gust*sin(Math.PI*u))
      const alpha=Math.min(1,u*7,(1-u)*9)*(.65+.33*l.size/7)
      const fold=.16+.84*Math.abs(cos(phase*1.22))
      blade(c,l,x,y,phase*.71+sin(phase)+gust,fold,alpha)
    }
    c.restore()
  }
}
