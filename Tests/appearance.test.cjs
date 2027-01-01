const fs=require('node:fs'),assert=require('node:assert/strict')
const appearance=fs.readFileSync('UI/appearance.css','utf8')
const styles=fs.readFileSync('UI/theme.css','utf8')+appearance
function luminance(hex){
  if(hex.length===3)hex=hex.replace(/./g,'$&$&')
  const [r,g,b]=hex.match(/../g).map(h=>parseInt(h,16)/255).map(n=>n<=.04045?n/12.92:((n+.055)/1.055)**2.4)
  return .2126*r+.7152*g+.0722*b
}
let count=0
for(const name of ['graphite','paper','ocean','contrast']){
  const tokens={}
  for(const [,theme,rules] of styles.matchAll(/:root(?:\[data-theme=(\w+)\])?\s*\{([^}]+)\}/g)){
    if(theme&&theme!==name)continue
    for(const [,key,hex] of rules.matchAll(/--(\w+):#([a-f0-9]{6}|[a-f0-9]{3})/ig))tokens[key]=luminance(hex)
  }
  function contrast(fg,bg,min=4.5){
    const a=tokens[fg],b=tokens[bg]
    const ratio=(Math.max(a,b)+.05)/(Math.min(a,b)+.05)
    assert(ratio>=min,name+' '+fg+' on '+bg+' '+ratio)
    count++
  }
  for(const bg of ['bg','side','raised','hover','tint','warningBg']){
    for(const fg of ['text','soft','muted','mint','red','accent'])contrast(fg,bg)
    contrast('control',bg,3)
  }
  for(const fg of ['syntax','string'])contrast(fg,'side')
  contrast('warn','warningBg')
  contrast('ink','accent');contrast('ink','mint')
}

// Validate token definitions, including enlarged text, independently of
// WebKit's rendered layout checks. Decorative hairlines use separate tokens.
const root=appearance.match(/:root\s*\{([^}]+)\}/)[1]
const tokens=Object.fromEntries([...root.matchAll(/--([\w-]+)\s*:\s*([^;\n]+)/g)].map(([,k,v])=>[k,v.trim()]))
const base=parseFloat(root.match(/font-size:\s*([\d.]+)%/)[1])/100
for(const [role,normal,leading] of [['body',15,24],['label',13,20],['title',20,28]]){
  const size=tokens['type-'+role],line=tokens['line-'+role]
  assert.match(size,/^[.\d]+rem$/)
  for(const preferred of [16,20,24]){
    const scaled=parseFloat(size)*preferred*base
    assert(Math.abs(scaled-normal*preferred/16)<.001,role+' font size')
    assert(Math.abs(scaled*Number(line)-leading*preferred/16)<.001,role+' line height')
  }
}
for(let n=4;n<=48;n+=4)assert.equal(tokens['s'+n],n+'px')
for(const [key,size] of Object.entries({'label-gap':4,'peer-gap':8,'panel-inset':16,'group-gap':24,target:28})){
  assert.equal(tokens[key],'var(--s'+size+')')
  assert(appearance.includes('var(--'+key+')'),'Unused spacing token '+key)
}
assert.equal(tokens.focus,'var(--accent)')
assert.match(appearance,/:focus-visible[^{]*\{[^}]*outline:2px solid var\(--focus\)/)
assert.match(appearance,/@media\s*\(pointer:coarse\)\s*\{\s*:root\s*\{[^}]*--target:var\(--s44\)/)
assert.match(appearance,/@media\s*\(prefers-reduced-motion:reduce\)[^{]*\{[^{]*\{[^}]*animation:none[^}]*transition:none/)
console.log('PASS '+count+' theme contrast pairs, relative typography, spacing, control targets, focus and reduced motion')
