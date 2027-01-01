'use strict'
const vm=require('node:vm'),assert=require('node:assert/strict'),fs=require('node:fs')
let time=Date.UTC(2026,10,5,13),seq=0
const alarms=new Map()
class Clock extends Date {static now(){return time}}
const env={Date:Clock,setTimeout:(f,delay)=>{alarms.set(++seq,{f,at:time+delay});return seq},clearTimeout:id=>alarms.delete(id)}
const weather=vm.runInNewContext(fs.readFileSync('UI/weather.js','utf8')+'\nForgeWeather',env)
const calm={code:0,wind:7,gust:19,precipitation:0,snowfall:0,temperature:21,time:time/1000}
for(const [key,codes] of Object.entries({
  winter:[71,73,75,77,85,86],rain:[51,53,55,56,57,61,63,65,66,67,80,81,82,95,96,99],clear:[0,1,2,3,45,48]
})){
  for(const code of codes)assert.equal(weather.conditions({...calm,code}).scene,key)
}
for(const [p,key] of [
  [{wind:20},'wind'],[{gust:35},'wind'],[{wind:19,gust:34},'clear'],
  [{precipitation:.1,wind:31},'rain'],[{snowfall:.1,precipitation:.1,gust:47},'winter']
])assert.equal(weather.conditions({...calm,...p}).scene,key)
for(const p of [{wind:NaN},{precipitation:-1},{time:time/1000-5400},{time:time/1000+1300},{code:'71'}])
  assert.equal(weather.conditions({...calm,...p}),null)
const city={name:'Toronto',latitude:43.65,longitude:-79.38}
const saved={season:'weather',weatherPlace:city}
for(const p of [null,{},{...city,longitude:181},{...city,latitude:true},{...city,name:''}])
  assert.equal(weather.place(p),null)
let ready=false,updates=0,requests=[]
const rpc=(op,params)=>new Promise(resolve=>{
  requests.push({op,params,resolve})
  if(op==='weatherCancel')resolve(true)
})
function step(ms){
  time+=ms
  for(const [id,x] of [...alarms])if(x.at<=time){alarms.delete(id);x.f()}
}
const flush=()=>new Promise(resolve=>setImmediate(resolve))
async function main(){
  const c=weather.create(rpc,()=>ready,()=>updates++)
  for(const season of ['auto','winter','south','off','rain','wind','spring','summer','autumn','weather']){
    c.apply({season})
  }
  c.apply(saved)
  assert.equal(requests.length,0)
  ready=true;c.sync();c.sync()
  assert.equal(requests.length,1)
  assert.equal(requests[0].op,'weatherCurrent')
  assert.equal(JSON.stringify(requests[0].params),'{"latitude":43.65,"longitude":-79.38}')
  requests[0].resolve(calm);await flush()
  assert.equal(c.reading().scene,'clear')
  assert.equal(updates,1)
  step(29*60000);assert.equal(requests.length,1)
  step(60000);assert.equal(requests.length,2)
  requests[1].resolve({...calm,time:time/1000,code:81});await flush()
  assert.equal(c.reading().scene,'rain')
  ready=false;c.sync()
  assert.equal(alarms.size,0)
  step(91*60000)
  assert.equal(c.reading(),null)
  ready=true;c.sync()
  requests.at(-1).resolve(null);await flush()
  assert.equal(c.reading(),null)
  const n=requests.length
  step(299999);assert.equal(requests.length,n)
  step(1);assert.equal(requests.length,n+1)
  const stale=requests.at(-1)
  c.apply({...saved,weatherPlace:{name:'Test',latitude:-23,longitude:20}})
  assert.equal(requests.at(-2).op,'weatherCancel')
  const latest=requests.at(-1)
  stale.resolve({...calm,time:time/1000,code:73});await flush()
  assert.equal(c.reading(),null)
  latest.resolve({...calm,time:time/1000,wind:42});await flush()
  assert.equal(c.reading().scene,'wind')
  step(30*60000)
  const pending=requests.at(-1)
  c.apply({season:'off'})
  assert.equal(requests.at(-1).op,'weatherCancel')
  pending.resolve({...calm,time:time/1000,code:71});await flush()
  assert.equal(alarms.size,0);assert.equal(c.reading(),null)
  assert.equal(requests.filter(x=>x.op==='weatherSearch').length,0)
  console.log('PASS weather mapping, opt-in, limited payload, refresh, stale values, offline retry, cancellation, changed city and Off')
}
main().catch(error=>{console.error(error);process.exitCode=1})
