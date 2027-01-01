// Normalize only complete, unambiguous structures. Never execute a model reply.
(function(root){
  'use strict'
  const size=1600
  const unwrap=s=>s.trim().replace(/^\x60{3}(?:json|python|py|javascript|js)?\s*\n([\s\S]*?)\n\x60{3}$/i,'$1').trim()
  const exact=(obj,names)=>obj&&typeof obj==='object'&&!Array.isArray(obj)&&
    names.length===Object.keys(obj).length&&names.every(k=>Object.hasOwn(obj,k))
  const limit=e=>/draft time limit|draft response limit|token limit|response limit|no visible answer/i.test(e?.message||'')
  const bounded=reply=>typeof reply==='string'&&reply.length>0&&reply.length<=size
  function field(reply,name){
    if(!bounded(reply))return ''
    const text=unwrap(reply)
    if(!text.startsWith('{'))return text
    try{
      const data=JSON.parse(text)
      if(exact(data,[name])&&typeof data[name]==='string')return data[name]
    }catch{}
    return ''
  }
  // A mixed code-and-tests answer is always rejected. On the one retry
  // the model can confirm its own literal examples in a clean response.
  // Never carry implementation text, comments or calls into that request.
  function retryExamples(reply,sig){
    if(!bounded(reply))return ''
    const lines=unwrap(reply).split('\n').map(s=>s.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|#.*/g,t=>t.startsWith('#')?'':t).trim()).filter(s=>/^assert\s/.test(s))
    if(lines.length<2)return ''
    const candidates=new Map()
    for(const line of lines){
      const key=line.match(/^assert\s+\w+\s*\((.*)\)\s*==\s*.+$/)?.[1]
      if(key===undefined)continue
      if(candidates.has(key)&&candidates.get(key)!==line)return ''
      candidates.set(key,line)
    }
    const rows=root.ForgeFeature.cases([...candidates.values()].join('\n'),sig.args.length,sig)
    if(!rows)return ''
    const data=JSON.stringify(rows.map(([args,value])=>[...args,value]))
    return data.length<=520?data:''
  }
  function examples(reply,sig){
    const fail=message=>({message})
    if(!bounded(reply))return fail('The test draft was empty or too long.')
    const count=sig.args.length, text=unwrap(reply)
    const parse=s=>root.ForgeFeature.cases(s,count,sig)
    const original=parse(text)
    if(original)return {rows:original}
    if(/^(?:def |function |import |from |const |let |class )/m.test(text))
      return fail('The draft included implementation code. Send test data alone.')
    if(/^assert\b/m.test(text))return fail('Use literal inputs and expected results for the requested function. Omit other code.')
    let rows
    try{rows=JSON.parse(text)}catch{
      try{rows=text.split('\n').map(line=>JSON.parse(line))}catch{
        return fail('The response was not a complete set of literal test rows.')
      }
    }
    if(exact(rows,['tests']))rows=rows.tests
    if(!Array.isArray(rows)||rows.length<2||rows.length>6)return fail('Provide two to six distinct examples.')
    const pairs=[],seen=new Set()
    for(const row of rows){
      let args,expected
      if(exact(row,['arguments','expected']))({arguments:args,expected}=row)
      else if(exact(row,['args','expected']))({args,expected}=row)
      else if(exact(row,['input','output'])){args=count===1?[row.input]:row.input;expected=row.output}
      else if(Array.isArray(row)&&row.length===2&&Array.isArray(row[0]))[args,expected]=row
      else if(Array.isArray(row)){args=row.slice(0,-1);expected=row.at(-1)}
      else return fail('Use only an array of arguments and the literal expected result per example.')
      if(!Array.isArray(args)||args.length!==count)return fail('Each test needs exactly '+count+' input value'+(count===1?'':'s')+' and one result.')
      if(seen.has(JSON.stringify(args)))return fail('Two tests used the same input. Use different inputs.')
      seen.add(JSON.stringify(args));pairs.push([args,expected])
    }
    const normalized=parse(JSON.stringify(pairs))
    return normalized?{rows:normalized}:fail('Only short literal strings, numbers, booleans or their arrays are supported.')
  }
  // A stated unresolved choice must not silently turn into an edit.
  function openChoice(text){
    if(!/\b(?:or|versus|vs\.?|whether)\b/i.test(text))return ''
    const parts=text.split(/(?<=[.?!])\s+|\n/)
    if(!/\b(?:undecided|unresolved|unspecified|not (?:yet )?(?:sure|decided|specified|chosen)|haven['’]t (?:chosen|decided)|still deciding|unclear|not clear|either\b.{1,120}\bor\b.{1,100}\?)/i.test(text))return ''
    return parts.find(s=>/\b(?:or|versus|vs\.?)\b/i.test(s))?.trim().slice(0,340)||text.slice(0,340)
  }
  function question(reply){
    const text=field(reply,'question')
    // A single short lead sentence is common. Display only the question.
    if(!/^[^?<>\[\]\x60]{1,360}\?$/.test(text))return ''
    const q=text.replace(/^[^.!?\n]{1,120}\.\s+(?=(?:which|what|how|should|do|does|would|can|could|is|are|when)\b)/i,'')
    if(q.length<8||q.length>240||!/^(?:which|what|how|should|do|does|would|can|could|is|are|when)\b[^?\r\n<>[\]\x60]*\?$/i.test(q))return ''
    return q
  }
  root.ForgeDrafts={retryExamples,examples,field,limit,openChoice,question}
})(globalThis)
