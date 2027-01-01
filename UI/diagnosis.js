// Trace a failing JS assertion through local modules to a small function. No model-selected files,
// directory walks or evaluation of source and test output.
(function(root){
  'use strict'
  const js=/\.[cm]?js$/i
  const testName=/(?:^|\/)(?:(?:__tests__|tests?)\/|(?:test|spec)[.-]|[^/]+[.-](?:test|spec)\.)/i
  const forbidden=/(?:^|\/)(?:node_modules|vendor|build|dist|coverage|fixtures?|generated|venv)(?:\/|$)/i
  function safe(path){
    return path.length<=240&&/^(?:[a-zA-Z0-9_-][\w.-]*\/){0,8}[a-zA-Z0-9_-][\w.-]*$/.test(path)&&!forbidden.test(path)
  }
  function testFile(log,base,entries){
    const plain=log.replace(/\x1b\[[0-9;]*m/g,'')
    const text=base?.startsWith('/')?plain.split('file://'+base+'/').join('').split('file://'+encodeURI(base)+'/').join('').split(base+'/').join(''):plain
    const refs=new Map()
    for(const [,path,line] of text.matchAll(/(?:^|[\s('"[])(?:\.\/)?((?:[\w-][\w.-]*\/)*[\w-][\w.-]*\.[cm]?js):(\d{1,6})(?=[:\s)\]'",]|$)/gm)){
      if(!safe(path)||!testName.test(path)||+line<1)continue
      if(!refs.has(path))refs.set(path,[])
      refs.get(path).push(Number(line))
    }
    if(refs.size){
      const [path,lines]=refs.entries().next().value
      return {path,lines:lines.slice(0,32)}
    }
    // A bare assertion is usable only if one test and one imported
    // function are unambiguous. Tool failures never authorize a guess.
    if(!/AssertionError|\bexpected\b.*\b(?:actual|received|got)\b/i.test(plain))return
    const files=entries.filter(x=>!x.directory&&safe(x.name)&&testName.test(x.name)&&js.test(x.name))
    if(files.length===1)return {path:files[0].name,lines:[]}
  }
  function resolve(from,spec){
    if(!spec.startsWith('./')&&!spec.startsWith('../'))return
    const parts=from.split('/').slice(0,-1)
    for(const part of spec.split('/')){
      if(part==='.')continue
      if(part==='..'){if(!parts.length)return;parts.pop()}
      else parts.push(part)
    }
    const path=parts.join('/')
    if(!safe(path)||testName.test(path)||(!js.test(path)&&parts.at(-1).includes('.')))return
    return path
  }
  function bindings(source,from){
    const entries=[]
    const lines=source.split(/\r?\n/)
    for(const line of lines){
      const match=line.match(/^\s*(?:const|let|var)\s+(\{[^}]+\}|[\w$]+)\s*=\s*require\(\s*['"]([^'"]+)['"]\s*\)\s*;?\s*$/)||
        line.match(/^\s*import\s+(\{[^}]+\}|[\w$]+)\s+from\s+['"]([^'"]+)['"]\s*;?\s*$/)
      if(!match)continue
      const path=resolve(from,match[2])
      if(!path)continue
      for(const item of match[1].replace(/[{}]/g,'').split(',')){
        const parts=item.trim().split(/\s*:\s*|\s+as\s+/)
        if(parts.length<=2&&parts.every(x=>/^[A-Za-z_]\w*$/.test(x)))entries.push({path,name:parts[0],alias:parts.at(-1)})
      }
    }
    return entries
  }
  function imported(source,ref){
    const entries=bindings(source,ref.path),lines=source.split(/\r?\n/)
    const candidates=ref.lines.length?ref.lines.map(n=>lines[n-1]||''):lines.filter(l=>/\b(?:assert|expect)\b/.test(l))
    const matches=entries.filter(({alias})=>candidates.some(line=>new RegExp('(?:^|[^\\w.$])'+alias+'\\s*\\(').test(line)))
    if(matches.length!==1)return
    const target=matches[0]
    const example=candidates.find(l=>new RegExp('\\b'+target.alias+'\\s*\\(').test(l)).trim().slice(0,164)
    return {...target,example}
  }
  const declaration=/^(?:const|let|var)\s+[a-zA-Z_$][\w$]*\s*=/
  function shape(line){
    const statement=line.trim().replace(/;$/,'')
    if(/[;{}\x60\\\x00-\x1f\x7f\u2028\u2029\u202a-\u202e\u2066-\u2069]|\/\/|\/\*|\*\//.test(statement))return
    if(/^return\s+\S/.test(statement))return 'return'
    const prefix=statement.match(declaration)?.[0]
    if(prefix&&statement.slice(prefix.length).trim())return prefix.replace(/\s/g,'')
  }
  function definition(content,name){
    if(!/^[a-zA-Z_]\w*$/.test(name))return
    const open=new RegExp('^(?:export\\s+(?:default\\s+)?)?(?:function\\s+'+name+'\\s*\\([^()]*\\)|(?:const|let)\\s+'+name+'\\s*=\\s*\\([^()]*\\)\\s*=>)\\s*\\{\\s*$')
    const eol=content.includes('\r\n')?'\r\n':'\n'
    const lines=content.split(eol)
    const start=lines.findIndex(x=>open.test(x))
    if(start<0||lines.slice(start+1).some(x=>open.test(x)))return
    const end=lines.findIndex((x,i)=>i>start&&/^};?\s*$/.test(x))
    if(end<start+2||end>start+32)return
    return {start,end,lines,eol}
  }
  function block(content,name){
    const def=definition(content,name)
    if(!def||def.end>def.start+9)return
    const {start,end,lines,eol}=def
    const body=lines.slice(start+1,end),roles=body.map(shape)
    if(roles.at(-1)!=='return'||roles.slice(0,-1).some(r=>!r||r==='return'))return
    const old=body.join(eol)
    if(old.length>1200||content.split(old).length!==2)return
    return {header:lines[start],body,roles,old,eol,n:start+2}
  }
  function inspect(answer,part){
    const text=answer.trim().replace(/^\x60{3}[\w-]*\r?\n([\s\S]+)\r?\n\x60{3}$/,'$1')
    const lines=text.split(/\r?\n/)
    if(lines[0].trim()===part.header.trim()&&/^};?$/.test(lines.at(-1).trim())){lines.pop();lines.shift()}
    if(lines.length!==part.body.length)return {line:'',reason:'Expected '+part.body.length+' function body lines but received '+lines.length+'.'}
    const mismatch=lines.findIndex((x,i)=>x.length>400||shape(x)!==part.roles[i])
    if(mismatch>=0)return {line:'',reason:'Line '+(mismatch+1)+' must keep its original '+(part.roles[mismatch]==='return'?'return statement':'declaration')+'.'}
    return {line:lines.map((line,i)=>part.body[i].match(/^[ \t]*/)[0]+line.trim()).join(part.eol)}
  }
  function replacement(answer,part){
    return inspect(answer,part).line
  }
  // A wrapper may return several independently computed values. Follow
  // just the assertion's field and its exact local binding. Reject dynamic
  // properties, chained expressions, ambiguous exports and multiple writers.
  function forwarded(content,from,target){
    const def=definition(content,target.name)
    if(!def)return
    const lines=def.lines.slice(def.start+1,def.end).map(s=>s.trim()).filter(Boolean)
    const output=lines.pop()?.match(/^return\s+(.+?)\s*;?$/)?.[1]
    if(!output)return
    const locals=new Map()
    for(const line of lines){
      const m=line.match(/^const\s+([A-Za-z_]\w*)\s*=\s*([^;]+?)\s*;?$/)
      if(!m||locals.has(m[1]))return
      locals.set(m[1],m[2])
    }
    let expression=output,field='',siblings=[]
    if(output.startsWith('{')){
      if(!output.endsWith('}'))return
      const fields=new Map()
      const m=target.example.match(new RegExp('\\b'+target.alias+'\\s*\\([^()]*\\)\\s*\\.\\s*([A-Za-z_]\\w*)\\b'))
      if(!m)return
      for(const pair of output.slice(1,-1).split(/,(?![^()]*\))/)){
        if(!pair.trim())continue
        const entry=pair.trim().match(/^([A-Za-z_]\w*)(?:\s*:\s*([A-Za-z_]\w*(?:\([^()]*\))?))?$/)
        if(!entry||fields.has(entry[1]))return
        fields.set(entry[1],entry[2]||entry[1])
      }
      field=m[1]
      siblings=[...fields.keys()].filter(key=>key!==field)
      expression=fields.get(field)
      if(!expression)return
    }
    expression=locals.get(expression)||expression
    const call=expression.match(/^([A-Za-z_]\w*)\s*\(([^()]*)\)$/)
    if(!call||locals.has(call[1])||call[2].split(',').some(s=>!/^([A-Za-z_]\w*|-?\d+(?:\.\d+)?)$/.test(s.trim())))return
    const found=bindings(content,from).filter(x=>x.alias===call[1])
    if(found.length!==1)return
    return {...found[0],example:expression,field,siblings}
  }
  // Translate a literal assertion into the called function's parameter order.
  // Do not evaluate JavaScript or infer the result of any transformed argument.
  function projectExample(content,caller,callee){
    const literal=/^(?:-?\d+(?:\.\d+)?|true|false|null)$/
    const assertion=caller.example.trim().match(/^assert\.(?:equal|strictEqual)\(\s*([A-Za-z_]\w*)\(([^()]*)\)(?:\.([A-Za-z_]\w*))?\s*,\s*([^,()]+?)\s*\);?$/)
    if(!assertion||assertion[1]!==caller.alias||(assertion[3]||'')!==callee.field||!literal.test(assertion[4]))return
    const args=assertion[2].split(',').map(v=>v.trim())
    const def=definition(content,caller.name)
    const params=def?.lines[def.start].match(/\(([^()]*)\)/)?.[1].split(',').map(v=>v.trim())
    if(!params||args.length!==params.length||!args.every(v=>literal.test(v))||
       !params.every(v=>/^[A-Za-z_]\w*$/.test(v))||new Set(params).size!==params.length)return
    const values=callee.example.slice(callee.example.indexOf('(')+1,-1).split(',').map(v=>{
      const key=v.trim()
      return literal.test(key)?key:args[params.indexOf(key)]
    })
    if(values.includes(undefined))return
    return 'assert.equal('+callee.alias+'('+values.join(', ')+'), '+assertion[4]+');'
  }
  // A subtask can omit a separate requirement about a different return
  // field. Retain shared constraints, unclassified text and cross-field rules.
  // Use the unmodified goal if a field-specific requirement is unclear.
  function focus(goal,field,siblings=[],wrapper=''){
    if(!field)return goal
    const words=key=>key.replace(/([a-z0-9])([A-Z])/g,'$1 $2').replaceAll('_',' ').trim().toLowerCase()
    const subject=words(field),others=siblings.map(words).filter(Boolean)
    const clauses=goal.split(/(?<=[.!?])\s+/)
    const about=(s,k)=>s.toLowerCase().startsWith(k+' must ')
    if(!subject||!clauses.some(s=>about(s,subject)))return goal
    return clauses.filter(s=>{
      if(wrapper&&s.toLowerCase()==='fix '+wrapper.toLowerCase()+'.')return false
      if(s.toLowerCase().includes(subject)||/\b(?:preserve|keep|without|avoid|only|never|don't|do not|must not|cannot|all|both fields|always)\b/i.test(s))return true
      return !others.some(k=>about(s,k))
    }).join(' ')
  }
  async function trace({test,base,listing,tools,pause,remaining,cache}){
    const ref=testFile(test.output,base,listing.entries)
    if(!ref||!listing.entries.some(x=>x.name===ref.path.split("/")[0]))pause('The failing tests did not identify a project source line or a test assertion. Review the test output.')
    const seen=new Set(),via=[],directories=new Map(cache?.directories||[['.',listing]])
    const read=async path=>{
      const file=await tools('read',{path,count:2000})
      if(file&&(file.truncated||file.path!==path||typeof file.content!=='string'))pause('Could not read a complete current copy of '+path+'.')
      return file
    }
    const more='Allow more steps in Settings to trace the failing test, edit and retest.'
    if(remaining()<(cache?.sources.has(ref.path)?3:4))pause(more)
    const spec=cache?.sources.get(ref.path)||await read(ref.path)
    if(!spec)return null
    let target=imported(spec.content,ref)
    if(!target)pause('The failing test did not identify a single local function. Review the assertion in '+ref.path+'.')
    const example=target.example
    let field='',siblings=[],wrapper='',projected=false
    while(target){
      const slash=target.path.lastIndexOf('/')
      const parent=slash<0?'.':target.path.slice(0,slash),stem=target.path.slice(slash+1)
      if(remaining()<(directories.has(parent)?3:4))pause(more)
      const dir=directories.get(parent)||await tools('list',{path:parent})
      if(!dir)return null
      directories.set(parent,dir)
      const matches=(dir.entries||[]).filter(x=>!x.directory&&js.test(x.name)&&
        (x.name===stem||!js.test(stem)&&x.name.replace(js,'')===stem))
      if(dir.truncated||matches.length!==1)pause('Could not uniquely resolve the local import in '+ref.path+'.')
      const path=(slash<0?'':parent+'/')+matches[0].name
      if(!safe(path)||testName.test(path))pause('The import does not point to a supported project source file.')
      if(seen.has(path)||seen.size>=4)pause('The import chain repeats or is too deep. Review '+path+'.')
      seen.add(path)
      const file=cache?.sources.get(path)||await read(path)
      if(!file)return null
      const next=forwarded(file.content,path,target)
      if(next){
        via.push(file)
        const local=projectExample(file.content,target,next)
        projected=!!local
        if(local)next.example=local
        if(!field){field=next.field;siblings=next.siblings;wrapper=target.alias}
        target=next
        continue
      }
      const part=block(file.content,target.name)
      if(part&&bindings(file.content,path).some(({alias})=>new RegExp('\\b'+alias+'\\s*\\(').test(part.old)))
        pause('Several calculations may contribute to the failure in '+path+'. Review the module before editing.')
      if(!part)pause('Could not isolate a small, unique function body in '+path+'. Review the code before editing.')
      // Display the implementation's own name, even when the caller
      // imported the function under an alias.
      const localExample=projected?target.example.replace('('+target.alias+'(','('+target.name+'('):example
      return {path,file,part,spec,example:localExample,name:target.name,via,directories,field,siblings,wrapper,projected}
    }
  }
  root.ForgeDiagnosis={testFile,resolve,imported,block,inspect,replacement,trace,forwarded,projectExample,focus}
})(globalThis)
