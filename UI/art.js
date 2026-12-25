// A deterministic contour drawing. Distant ridges fade into the paper and
// short bands of the same drawing are sampled below the waterline.
function paintLandscape() {
  const canvas = document.getElementById('landscape')
  const c = canvas.getContext('2d'), S = 2.5
  c.scale(S,S)
  const horizon=117
  let seed=265
  const random = () => (seed = (seed*16807)%2147483647)/2147483647
  const bell = (x,w) => Math.exp(-x*x/(2*w*w))
  function glow(x,y,w,h,color) {
    c.save();c.translate(x,y);c.scale(w,h)
    const g=c.createRadialGradient(0,0,0,0,0,1)
    g.addColorStop(0,color);g.addColorStop(1,'rgba(33,150,143,0)')
    c.fillStyle=g;c.fillRect(-1,-1,2,2);c.restore()
  }
  glow(330,115,284,108,'rgba(19,116,111,.30)')
  glow(330,96,95,86,'rgba(76,217,186,.13)')
  for(let i=0;i<195;i++) {
    const x=random()*532+64,y=random()*90+12,r=random()**5*.9+.27
    c.fillStyle='rgba(173,239,224,'+(0.16+random()*.66)*bell(x-330,143)*Math.min(1,y/43)+')'
    c.beginPath();c.arc(x,y,r,0,2*Math.PI);c.fill()
  }
  for(const [x,y,r] of [[248,42,3.4],[405,25,2.4],[183,64,2.7],[451,58,3.2],[289,21,1.8]]){
    glow(x,y,r*3,r*3,'rgba(111,254,209,.18)')
    c.fillStyle='#b5ffeb'; c.beginPath()
    for(let i=0;i<8;i++){
      const a=i*Math.PI/4, d=i%2===0?r:r*.18
      c.lineTo(x+Math.sin(a)*d,y+Math.cos(a)*d*1.25)
    }
    c.fill()
  }
  const moon=c.createLinearGradient(0,51,0,114)
  moon.addColorStop(0,'#defff2');moon.addColorStop(.44,'#89edd3');moon.addColorStop(1,'#34867f')
  c.fillStyle=moon;c.beginPath();c.arc(330,83,30,0,2*Math.PI);c.fill()
  for(let i=0;i<11;i++) {
    const y=86+i*2.3,w=Math.sqrt(900-(y-83)**2)
    c.fillStyle='rgba(19,53,52,'+(.17+i*.037)+')';c.fillRect(330-w,y,w*2,.55+i*.105)
  }
  const ridges=[
    [[50,117],[146,91],[199,71],[223,82],[239,74],[267,90],[282,80],[309,89],[330,99],[363,81],[375,85],[405,67],[432,71],[453,85],[468,84],[542,107],[621,117]],
    [[36,116],[112,98],[150,83],[170,89],[205,71],[241,51],[261,69],[273,67],[295,85],[310,90],[330,105],[363,94],[381,79],[407,92],[441,70],[465,80],[492,78],[543,105],[620,117]],
    [[32,117],[111,102],[146,78],[166,80],[185,66],[199,82],[230,85],[249,77],[283,97],[297,97],[328,111],[353,99],[365,95],[391,72],[419,45],[445,61],[454,73],[472,68],[509,89],[562,94],[631,117]],
    [[41,116],[101,105],[143,88],[171,98],[204,87],[228,97],[247,94],[289,107],[309,113],[330,116],[362,107],[377,104],[396,92],[416,87],[425,89],[475,72],[495,81],[520,78],[561,104],[636,117]]
  ]
  ridges.forEach((pts,j)=>{
    const sample=(x)=>{
      const i=pts.findIndex(p=>p[0]>=x)
      if(i<=0)return horizon
      const [a,b]=pts[i-1],[d,e]=pts[i]
      const noise=Math.sin(x*.3+j)*1.3+Math.sin(x*.7)*.72+Math.sin(x*1.91+j)*.62+Math.sin(x*3.55)*.39
      return b+(e-b)*(x-a)/(d-a)+noise
    }
    const heights=Array.from({length:1321},(_,i)=>sample(i*.5))
    c.save();c.beginPath();c.moveTo(0,horizon)
    for(let i=0;i<heights.length;i++) c.lineTo(i/2,heights[i])
    c.lineTo(660,horizon);c.closePath();c.clip()
    const fill=c.createLinearGradient(0,55,0,horizon)
    fill.addColorStop(0,['#123b3d','#173d40','#153339','#142a30'][j])
    fill.addColorStop(1,['#296963','#205351','#153738','#102222'][j])
    c.fillStyle=fill;c.fillRect(0,10,660,110)
    for(let k=0;k<45;k++) {
      const t=k/44
      c.lineWidth=k===0?1.9:.58
      c.beginPath()
      for(let x=0;x<660;x+=.75){
        const source=x+(x<330?1:-1)*(t*54+Math.sin(x*.04+j)*t*17)+Math.sin(t*7)*4
        const y=heights[Math.max(0,Math.min(1320,Math.round(source*2)))]
        const height=horizon-y
        const py=y+(height*.9+30)*t+Math.sin(.043*x+k*.5)*t*3
        c.lineTo(x,py)
      }
      c.strokeStyle='rgba(122,244,210,'+(k===0?.87:((.19+.23*j/3)*(1-t)))+')'
      c.stroke()
    }
    for(let x=100;x<575;x+=1.7){
      const y=sample(x)
      c.fillStyle='rgba(196,255,235,'+random()*.63+')'
      c.fillRect(x,y+random()*4,random()*1.1,.7)
    }
    c.restore()
  })
  glow(330,116,160,12,'rgba(70,237,200,.26)')
  const water=c.createLinearGradient(110,0,550,0)
  water.addColorStop(0,'#254346');water.addColorStop(.5,'#97ffe1');water.addColorStop(1,'#254346')
  c.fillStyle=water;c.fillRect(70,116.5,520,.8)
  for(let i=0;i<113;i++) {
    const dy=i*.5
    c.globalAlpha=.54*(1-dy/57)**1.5
    c.drawImage(canvas,0,(116-dy*1.37)*S,660*S,1.5,(random()-.5)*(13+dy*.38),117.5+dy,660,.6)
  }
  c.globalAlpha=1
  for(let i=0;i<410;i++) {
    const x=330+(random()-.5)*460,y=random()**2*56
    const strength=bell(y,21)*(.13+.65*bell(x-330,36))
    c.fillStyle='rgba(134,245,222,'+(strength*random())+')'
    c.fillRect(x,118+y,random()*18+1,random()*.88+.24)
  }
  c.globalCompositeOperation='destination-in'
  const fade=c.createLinearGradient(0,0,660,0)
  for (const [k,a] of [[0,0],[.1,.03],[.2,.45],[.31,1],[.69,1],[.8,.45],[.9,.03],[1,0]]) fade.addColorStop(k,'rgba(0,0,0,'+a+')')
  c.fillStyle=fade;c.fillRect(0,0,660,184)
  const bottom=c.createLinearGradient(0,134,0,184)
  bottom.addColorStop(0,'black');bottom.addColorStop(1,'transparent')
  c.fillStyle=bottom;c.fillRect(0,0,660,184)
}
