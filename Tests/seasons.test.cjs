'use strict'
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
let now=0,id=0,focus=true,frames=[],timers=new Map(),resize,mutate,intersect
function eventTarget(props={}){
  const handlers={}
  return Object.assign(props,{
    addEventListener(k,handler){handlers[k]=handler},
    fire(k,e={}){handlers[k](e)}
  })
}
const win=eventTarget({devicePixelRatio:2}),media=eventTarget({matches:false})
const ctx={setTransform(){},clip(){},clearRect(){}},canvas={getContext(){return ctx}}
const elements={
  input:eventTarget({get value(){throw Error('Decoration read private draft')}}),
  modal:eventTarget({open:false}),
  composer:eventTarget({getBoundingClientRect:()=>({left:18})}),
  seasonRim:{hidden:true,clientWidth:700,clientHeight:72,dataset:{},querySelector(){return canvas}}
}
const doc=eventTarget({getElementById:id=>elements[id],hasFocus:()=>focus,hidden:false})
const env={
  window:win,document:doc,matchMedia:()=>media,
  performance:{now:()=>now},
  Path2D:class{rect(){}roundRect(){}},
  setTimeout(fn,delay){timers.set(++id,{fn,delay});return id},clearTimeout(id){timers.delete(id)},
  ResizeObserver:class{constructor(cb){resize=cb}observe(){}},
  IntersectionObserver:class{constructor(cb){intersect=cb}observe(){}},
  MutationObserver:class{constructor(cb){mutate=cb}observe(){}}
}
for(const name of ['Winter','Spring','Summer','Autumn']){
  env['forge'+name]=()=>((ctx,t,pulse,x)=>frames.push({name,t,pulse,x}))
}
for(const file of ['weather','weatherArt']){
  const name=file==='weather'?'ForgeWeather':'ForgeWeatherArt'
  env[name]=vm.runInNewContext(fs.readFileSync('UI/'+file+'.js','utf8')+'\n'+name,env)
}
const seasons=vm.runInNewContext(fs.readFileSync('UI/seasons.js','utf8')+'\nForgeSeasons',env)
const north='winter winter spring spring spring summer summer summer autumn autumn autumn winter'.split(' ')
for(let m=0;m<12;m++){
  const date=new Date(2028,m,1)
  assert.equal(seasons.resolve('auto',date),north[m])
  assert.equal(seasons.resolve('south',date),north[(m+6)%12])
  assert.equal(seasons.resolve(undefined,date),north[m])
  assert.equal(seasons.resolve('invalid',date),north[m])
  for(const name of new Set([...north,'off']))assert.equal(seasons.resolve(name,date),name)
}
const app=seasons.mount()
const count=()=>[...timers.values()].filter(t=>t.delay<=50).length
function next(){
  for(const [id,t] of timers){
    if(t.delay>50)continue
    now+=t.delay;timers.delete(id);t.fn();return
  }
  assert.fail('Missing animation frame')
}
app.apply({},'graphite')
assert.equal(timers.size,2)
app.apply({season:'spring'},'graphite')
assert.equal(timers.size,1)
assert.equal(frames.at(-1).name,'Spring')
assert.equal(canvas.width,1400)
assert.equal(canvas.height,172)
elements.input.fire('input');next()
assert(frames.at(-1).pulse>0)
elements.composer.fire('pointerdown',{clientX:300});next()
assert.equal(frames.at(-1).x,282)
now+=13000;next();assert.equal(count(),0)
elements.input.fire('input');assert.equal(count(),1)
for(const toggle of [
  x=>{doc.hidden=x;doc.fire('visibilitychange')},
  x=>{focus=!x;win.fire(x?'blur':'focus')},
  x=>{media.matches=x;media.fire('change')},
  x=>{elements.modal.open=x;mutate()},
  x=>intersect([{isIntersecting:!x}]),
  x=>app.setBusy(x)
]){
  toggle(true);elements.input.fire('input');assert.equal(count(),0)
  toggle(false);assert.equal(count(),1)
}
elements.seasonRim.clientWidth=247;resize();assert.equal(canvas.width,494)
app.apply({season:'summer'},'contrast');assert.equal(count(),0)
app.apply({season:'autumn',seasonMotion:false},'paper');assert.equal(count(),0)
assert.equal(frames.at(-1).name,'Autumn')
app.apply({season:'off'},'paper')
assert.equal(elements.seasonRim.hidden,true)
assert.equal(canvas.width,0);assert.equal(timers.size,0)
console.log('PASS seasons by month and hemisphere, fixed and off choices, local typing response, idle, blur, background, motion, contrast, resize and active-run suspension')
