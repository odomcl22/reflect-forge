// After a passing staged feature, run each alternative in its own disposable copy
// with the same tests. Only the caller may run tests or change the project.
// A surviving alternative can be equivalent. It is evidence to ask for a more
// discriminating example, never an implementation to save or an expected value.
(function(root){
  'use strict'
  const boundary={'<':'<=','<=':'<','>':'>=','>=':'>','==':'!=','!=':'==','===':'!==','!==':'==='}
  const arithmetic={'+':'-','-':'+','*':'+','/':'-','//':'-','%':'+'}
  const similar={
    casefold:'lower',lower:'upper',upper:'lower',lstrip:'rstrip',rstrip:'lstrip',
    startswith:'endswith',endswith:'startswith',isalpha:'isalnum',isalnum:'isalpha',
    min:'max',max:'min',any:'all',all:'any',floor:'ceil',ceil:'floor',
    toLowerCase:'toUpperCase',toUpperCase:'toLowerCase',trimStart:'trimEnd',
    trimEnd:'trimStart',startsWith:'endsWith',endsWith:'startsWith',replaceAll:'replace'
  }
  const removable=new Set(('strip lstrip rstrip lower upper casefold capitalize title replace replaceAll '+
    'trim trimStart trimEnd toUpperCase toLowerCase reverse concat slice substring').split(' '))
  const unary=new Set('abs round sorted floor ceil trunc'.split(' '))
  const advice={
    'Comparison boundary':'Use values exactly on and just outside the comparison boundary.',
    'Arithmetic operator':'Use unequal nonzero values that distinguish the required calculation.',
    'Omitted rounding or ordering':'Use an unsorted, negative or fractional input where the operation matters.',
    'Changed constant':'Test a value near the numeric threshold or index.',
    'Unchanged argument':'Choose an input whose result must differ from the input.'
  }
  for(const name of removable)advice['Omitted '+name]='Choose input where '+name+' changes the result.'
  for(const [from,to] of Object.entries(similar))
    advice[from+' changed to '+to]='Choose input where '+from+' and '+to+' give different results.'

  // A token stream keeps quoted operators and digits intact. Refuse incomplete
  // strings, unbalanced delimiters and unsupported syntax instead of guessing.
  function tokens(s){
    const scan=/\s+|'[^'\\]*'|"[^"\\]*"|[A-Za-z_]\w*|\d+(?:\.\d+)?|===|!==|==|!=|<=|>=|\/\/|&&|\|\||[-+*%/()[\],.:?!=<>&|]/gy
    const parts=[],stack=[]
    while(scan.lastIndex<s.length){
      const m=scan.exec(s)
      if(!m)return
      const t=m[0]
      if(!t.trim())continue
      const item={t,start:m.index,end:scan.lastIndex}
      if(t==='('||t==='[')stack.push(item)
      if(t===')'||t===']'){
        const open=stack.pop()
        if(!open||open.t!==(t===')'?'(':'['))return
        open.close=item
      }
      parts.push(item)
    }
    if(!stack.length)return parts
  }
  function variants(expr,sig,py){
    const validate=root.ForgeFeature?.expression
    if(!validate||typeof expr!=='string'||!Array.isArray(sig?.args)||!sig.args.length||
       typeof sig.head!=='string'||!sig.args.every(s=>typeof s==='string'&&/^[a-zA-Z]\w*$/.test(s)))return []
    const source=validate(expr,sig,py)
    if(!source)return []
    const parts=tokens(source)
    if(!parts)return []
    const seen=new Set([source]),out=[]
    function add(value,label){
      if(out.length===3||seen.has(value)||validate(value,sig,py)!==value)return
      seen.add(value);out.push({expr:value,label})
    }
    const replace=(a,b,value,label)=>add(source.slice(0,a.start)+value+source.slice(b.end),label)
    for(const [i,item] of parts.entries()){
      const {t}=item,prev=parts[i-1],next=parts[i+1]
      if(!prev||!next)continue
      if(Object.hasOwn(boundary,t))replace(item,item,boundary[t],'Comparison boundary')
      if(Object.hasOwn(arithmetic,t)&&/^(?:[a-zA-Z0-9'"]|[)\]])/.test(prev.t)&&
         !['if','else','and','or','not','in'].includes(prev.t)&&/^[a-zA-Z0-9'"(]/.test(next.t))
        replace(item,item,arithmetic[t],'Arithmetic operator')
    }
    for(const [i,item] of parts.entries()){
      const {t}=item,prev=parts[i-1],open=parts[i+1]
      if(open?.t!=='(')continue
      const method=prev?.t==='.',math=method&&parts[i-2]?.t==='Math'
      if(Object.hasOwn(similar,t))replace(item,item,similar[t],t+' changed to '+similar[t])
      if(method&&removable.has(t))replace(prev,open.close,'','Omitted '+t)
      if(unary.has(t)&&(!method||math)&&parts[i+3]===open.close&&sig.args.includes(parts[i+2].t))
        replace(math?parts[i-2]:item,open.close,parts[i+2].t,'Omitted rounding or ordering')
    }
    for(const item of parts){
      if(/^\d+$/.test(item.t)&&Number(item.t)<100000)
        replace(item,item,String(Number(item.t)+1),'Changed constant')
    }
    for(const name of sig.args)if(parts.some(p=>p.t===name))add(name,'Unchanged argument')
    return out
  }
  function hint(survivors){
    if(!Array.isArray(survivors))return ''
    const tips=new Set()
    for(const item of survivors.slice(0,3)){
      if(typeof item?.label==='string'&&Object.hasOwn(advice,item.label))tips.add(advice[item.label])
    }
    return tips.size?[...tips].join(' ')+' Derive expected values from the request. Keep all existing cases.':''
  }
  root.ForgeStrength={variants,hint}
})(globalThis)
