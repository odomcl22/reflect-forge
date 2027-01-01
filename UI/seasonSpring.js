// A pair of small meadow banks. Build the paths once, then shear each
// rooted spray in the breeze, leaving its base attached to the field.
function forgeSpring({w,h,theme,random}){
  const {sin,cos,PI}=Math, tau=PI*2, paper=theme==='paper'
  const s=Math.min(h/80,w/285), layers=[]
  const green=paper?['#264c41','#396449','#538153','#82a15e','#aac66d']:
                    ['#254b40','#3e7052','#699865','#9cc674','#d2e792']
  const cream=paper?'#fffae7':'#fff9dc'
  const rand=(a,b)=>a+(b-a)*random()
  // Local coordinates in a spray are measured up from the rim.
  function spray(x){
    const shapes=new Map()
    layers.push({x,phase:rand(0,tau),shapes})
    function path(color){
      if(!shapes.has(color))shapes.set(color,new Path2D())
      return shapes.get(color)
    }
    function oval(color,x,y,a,b,angle=0){
      const p=path(color)
      p.moveTo(x+a*cos(angle),y+a*sin(angle))
      p.ellipse(x,y,a,b,angle,0,tau)
    }
    function leaf(color,x,y,dx,dy,half){
      const p=path(color),k=half/Math.hypot(dx,dy),u=dy*k,v=-dx*k
      p.moveTo(x,y)
      p.bezierCurveTo(x+u+dx*.25,y+v+dy*.25,x+u+dx*.5,y+v+dy*.5,x+dx,y+dy)
      p.quadraticCurveTo(x+dx*.42-u*1.32,y+dy*.42-v*1.32,x,y)
    }
    function stem(X,H,side,n){
      const p=path(green[2])
      p.moveTo(-.7,0)
      p.quadraticCurveTo(-X*.24-.55,-H*.5,X-.4,-H)
      p.lineTo(X+.4,-H)
      p.quadraticCurveTo(-X*.24+.55,-H*.5,.7,0)
      for(let i=0;i<n;i++){
        const a=(i+1)/(n+1.5), x=X*a*(1.48*a-.48)
        const d=(i%2?side:-side)*rand(.14,.27)*H*(1-a*.55)
        leaf(green[i%2?3:1],x,-H*a,d,-Math.abs(d)*rand(.66,1.3),Math.abs(d)*.34)
        leaf(green[i%2?4:2],x,-H*a,d*.8,-Math.abs(d)*.86,Math.abs(d)*.07)
      }
    }
    return {leaf,oval,stem}
  }
  function bloom(x,H,r,kind){
    const {stem,oval}=spray(x),X=rand(-8,8)
    stem(X,H,X<0?1:-1,Math.round(H/13))
    if(kind==='lavender'){
      for(let k=0;k<9;k++){
        const dir=k%2?1:-1, offset=1+k*.14
        oval(['#ecd9ff','#bf96e9','#8a6ab9'][Math.floor(k/3)],
          X+dir*offset-X*k*.029,k*1.45-H,1.2+k*.1,.86+k*.043,dir*-.96)
      }
      return
    }
    const tilt=rand(-.55,.55),squash=rand(.67,.92),gold=kind==='gold'
    oval(paper?'#936d3a':'#ae863c',X,1-H,r*.86,r*.48,tilt)
    for(let i=0;i<9;i++){
      const a=tau*i/9,u=r*.56*cos(a),v=r*.56*sin(a)*squash
      oval(i%2?(gold?'#ffda72':cream):(gold?'#ffad41':'#e8d6a3'),
        X+u*cos(tilt)-v*sin(tilt),u*sin(tilt)+v*cos(tilt)-H,r*rand(.44,.59),r*.245,a+tilt)
    }
    oval('#ac5c20',X,.48-H,r*.36,r*.29,tilt)
    oval('#ffc444',X,-H,r*.31,r*.25,tilt)
    oval('#ffed95',X-r*.1,-H-r*.1,r*.13,r*.08)
  }
  function bank(left,right,mirror){
    const width=right-left
    const pos=u=>left+width*(mirror?1-u:u)
    const count=Math.max(6,Math.ceil(width/28))
    // Soft silhouettes behind the taller stems.
    for(let i=0;i<count;i++){
      const u=(i+.5)/count,H=(8+sin(u*PI)*23)*rand(.5,1.05)
      const {leaf}=spray(pos(u))
      for(let k=0;k<8;k++)
        leaf(green[k%2],rand(-6,6),0,rand(-11,11),-H*rand(.42,1),rand(.6,2.9))
    }
    const tall=mirror?1:.92
    bloom(pos(.23),37,0,'lavender')
    bloom(pos(.73),mirror?43:32,0,'lavender')
    bloom(pos(.51),66*tall,6.45)
    bloom(pos(.38),mirror?46:51,5.05)
    bloom(pos(.625),mirror?55:47,4.3,'gold')
    bloom(pos(.82),mirror?21:28,3.3,'gold')
    if(width>160){
      bloom(pos(.13),24,3.4)
      bloom(pos(.315),32,3.1,'gold')
      bloom(pos(.90),18,0,'lavender')
    }
    // Alternating leafy fronds break up the silhouettes of the stems.
    for(let i=0;i<count;i++){
      const u=(i+rand(.15,.85))/count,H=(10+sin(u*PI)*26)*rand(.55,1)
      const {stem,oval}=spray(pos(u))
      const bend=rand(-9,9)
      stem(bend,H,i%2?1:-1,5)
      if(i%3===1)oval('#ec9c7b',bend,-H,1.7,2.4,bend*.07)
    }
    for(let i=0;i<count;i++){
      const u=(i+.5)/count,span=width/count/s,cap=sin(u*PI)
      const {leaf,oval}=spray(pos(u))
      for(let k=0;k<28;k++){
        const x=rand(-.55,.55)*span
        const len=(4+10*cap)*rand(.18,1.2)
        leaf(green[k%4],x,rand(-.5,1),rand(-6,6),-len,rand(.4,1.6))
      }
      for(let k=0;k<19;k++){
        const x=rand(-.5,.5)*span,y=rand(-4,1.5)
        oval(green[k%5],x,y,rand(.55,2.15),rand(.44,1.1),rand(-1,1))
      }
      if(i%3===1){
        leaf(green[2],0,-1,4,7,1.9)
        leaf(green[3],1,-1,-3,4.8,1.6)
      }
    }
  }
  bank(22,.456*w,false)
  bank(.559*w,w-22,true)
  const pollen=Array.from({length:Math.ceil(w/48)},()=>[rand(.15,.85)*w,random(),rand(.52,1.02)])
  return function(ctx,t,pulse,at){
    ctx.save()
    ctx.beginPath()
    ctx.rect(14,0,w-28,h+7)
    ctx.clip()
    const breeze=sin(t*1.35)*.025
    for(const {x,phase,shapes} of layers){
      const dx=x-at
      const wind=breeze+.022*sin(t*2.3+x*.032)+.012*sin(t*3+phase)+
                 pulse*dx*.0022/(1+dx*dx/3900)
      ctx.save()
      ctx.transform(s,0,-wind*s,s,x,h)
      for(const [color,path] of shapes){ctx.fillStyle=color;ctx.fill(path)}
      ctx.restore()
    }
    ctx.fillStyle=paper?'#b8862a':'#ffe4a1'
    for(const [x,seed,r] of pollen){
      const age=(seed+t*.075)%1
      ctx.globalAlpha=.55*sin(PI*age)
      ctx.beginPath()
      ctx.arc(x+6*sin(age*tau),h-(12+56*age)*s,s*r,0,tau)
      ctx.fill()
    }
    // A single bee hovers between the banks.
    ctx.globalAlpha=1
    ctx.translate(w*(.49+.075*sin(t*.74)),h-s*(54+6*sin(t*1.65)+2*cos(t*3.7)+pulse*5))
    ctx.scale(s,s)
    ctx.rotate(-.24+sin(t*2)*.14)
    function spot(color,x,y,a,b,angle){
      ctx.fillStyle=color
      ctx.beginPath()
      ctx.ellipse(x,y,a,b,angle,0,tau)
      ctx.fill()
    }
    const wing=paper?'#83c8ccce':'#e5ffffd9',angle=.34+.42*sin(t*18)
    spot(wing,-1.8,-2.3,2.8,1.32,angle)
    spot(wing,.82,-2.4,2.33,1.15,angle-1.62)
    spot('#5f432b',0,0,3.6,2.3,0)
    spot('#ffbc38',-.6,0,2.7,2.12,0)
    spot('#493023',-.9,0,.65,2.06,0)
    spot('#33261f',2.4,0,1.51,1.84,0)
    ctx.restore()
  }
}
