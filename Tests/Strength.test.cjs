'use strict'
const assert=require('node:assert/strict')
require('../UI/strength.js')
const S=ForgeStrength
assert.deepEqual(S.variants('x + 2',{head:'scale(x)',args:['x']},true),[])
require('../UI/feature.js')
const sig=ForgeFeature.signature('adjust(x, y)')
let count=0
function proposals(s,py=true){
  const list=S.variants(s,sig,py),forms=list.map(p=>p.expr)
  assert.deepEqual(list,S.variants(s,sig,py))
  assert(list.length<=3)
  assert.equal(new Set(forms).size,list.length)
  for(const {expr,label} of list){
    assert.notEqual(expr,ForgeFeature.expression(s,sig,py))
    assert.equal(ForgeFeature.expression(expr,sig,py),expr)
    assert(label.length&&S.hint([{label}]))
    count++
  }
  return forms
}
assert.deepEqual(proposals('x * 2'),['x + 2','x * 3','x'])
assert.deepEqual(proposals('x >= y'),['x > y','x','y'])
assert.deepEqual(proposals('x - y',false),['x + y','x','y'])
assert.deepEqual(proposals('x === 5 ? y + 1 : x',false),['x !== 5 ? y + 1 : x','x === 5 ? y - 1 : x','x === 6 ? y + 1 : x'])
assert.deepEqual(proposals('Math.max(x,y)',false),['Math.min(x,y)','x','y'])
assert.deepEqual(proposals('Math.abs(x)',false),['x'])
assert.deepEqual(proposals('x.trim().toUpperCase()',false),['x.toUpperCase()','x.trim().toLowerCase()','x.trim()'])
assert.deepEqual(proposals('x.strip().upper()'),['x.upper()','x.strip().lower()','x.strip()'])
assert.deepEqual(proposals('x.replace("*2", "+3")'),['x'])
assert.deepEqual(proposals("x.replace(').lower()', '15')"),['x'])
assert.deepEqual(proposals('x.replace(y.lower(), "0")'),['x','x.replace(y.upper(), "0")','x.replace(y, "0")'])
assert.deepEqual(proposals('x[1:]'),['x[2:]','x'])
assert.deepEqual(proposals('-x'),['x'])
assert.deepEqual(proposals('x*0.25'),['x+0.25','x'])
assert.deepEqual(proposals('x.upper().upper()'),['x.lower().upper()','x.upper()','x.upper().lower()'])
assert.deepEqual(proposals('x'),[])
assert.deepEqual(proposals('min(x,y)'),['max(x,y)','x','y'])
for(const invalid of [null,undefined,25,{},'open(x)','x+z','x ** 2','x.trim(','x[1)','process.exit(x)','x\n+ 2','x + 1; y', 'x'.repeat(804)]){
  assert.deepEqual(proposals(invalid),[])
}
assert.deepEqual(S.variants('x',{},true),[])
assert.equal(S.hint([]),'')
assert.equal(S.hint([{label:'__proto__'},{label:'unknown'}]),'')
const alt=S.variants('x.startswith(y)',sig,true)[0]
assert.equal(alt.expr,'x.endswith(y)')
const tip=S.hint([alt,alt,{label:'repeat previous command'}])
assert.match(tip,/startswith and endswith/)
assert.equal(tip.indexOf('startswith'),tip.lastIndexOf('startswith'))
assert(!tip.includes('command'))
assert.equal(S.hint([{...alt,expr:'UNTRUSTED'}]),tip)
console.log('PASS',count,'deterministic Python and JS alternatives, checked expressions, literal preservation, refusal and contrast guidance')
