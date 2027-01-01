// Conservative unittest traceback resolution. No eval, dynamic imports, shell
// commands, or file paths chosen by the model. Unknown shapes need review.
(function(root){
  'use strict'
  const safe=p=>p.length<=200&&/^(?:[A-Za-z_]\w*\/){0,7}[A-Za-z_]\w*\.py$/.test(p)&&
    !/(?:^|\/)(?:vendor|dist|build|generated|fixtures|venv|__pycache__)\//i.test(p)
  const isTest=p=>/(?:^|\/)(?:tests?\/|test\w*\.py$|\w+_test\.py$)/i.test(p)
  function failure(output,base){
    const block=output.split(/^(?:FAIL|ERROR): /m)[1]?.split(/^={8,}|^-{8,}\nRan /m)[0]
    if(!block)return
    const frames=[]
    for(const m of block.matchAll(/^\s*File "([^"\r\n]+)", line (\d+)(?:, in ([\w.]+))?/gm)){
      const path=base?.startsWith('/')&&m[1].startsWith(base+'/')?m[1].slice(base.length+1):m[1]
      if(safe(path)&&+m[2]>0)frames.push({path,n:+m[2],name:m[3]})
    }
    const ref=frames.find(f=>isTest(f.path))
    if(!ref)return
    const error=block.match(/^(\w*(?:Error|Exception): .+)$/m)?.[1]?.slice(0,240)
    if(!error)return
    return {ref,error,source:frames.slice(frames.indexOf(ref)+1).filter(f=>!isTest(f.path)).at(-1)}
  }
  function symbols(text,statement){
    const found=[]
    for(const row of text.split(/\r?\n/)){
      const parsed=row.match(/^\s*(?:from\s+([A-Za-z_][\w.]*)\s+)?import\s+([\w., \t]+)(?:\s*#.*)?$/)
      if(!parsed)continue
      for(const token of parsed[2].split(',')){
        const m=token.trim().match(/^([A-Za-z_][\w.]*)(?:\s+as\s+([A-Za-z_]\w*))?$/)
        if(!m)continue
        const alias=m[2]||m[1],prefix=parsed[1]
        const hit=statement.match(new RegExp('(?:^|[^\\w.])'+alias.replaceAll('.','\\.')+'(?:\\.([A-Za-z_]\\w*))?\\s*\\('))
        if(!hit)continue
        const module=hit[1]?[prefix,m[1]].filter(Boolean).join('.'):prefix
        if(!module||!module.split('.').every(v=>/^[A-Za-z_]\w*$/.test(v)))continue
        found.push({stem:module.replaceAll('.','/'),name:hit[1]||m[1]})
      }
    }
    if(found.length===1)return found[0]
  }
  // Pin a unique statement in one top-level function. A single returned
  // expression is sufficient. Multiple branches require an exact stack frame.
  function locate(text,name,n){
    const lines=text.split(/\r?\n/),hits=[]
    for(const [i,line] of lines.entries()){
      const def=line.match(/^def\s+([a-zA-Z_]\w*)\s*\(.*\).*:\s*(?:#.*)?$/)
      if(!def||def[1]!==name)continue
      let j=i+1
      for(;j<lines.length&&(!lines[j].trim()||/^[\s#]/.test(lines[j]));j++);
      hits.push({start:i,end:j})
    }
    if(hits.length!==1)return
    const {start,end}=hits[0],body=lines.slice(start+1,end)
    if(body.some(l=>/^\s+(?:def|class|async def)\s/.test(l)))return
    const returns=body.map((l,i)=>/^[ \t]+return\b/.test(l)?start+i+1:-1).filter(i=>i>=0)
    const index=n?n-1:returns.length===1?returns[0]:-1
    if(index<=start||index>=end)return
    const old=lines[index],indent=body.find(l=>/^[ \t]+[^#\s]/.test(l))?.match(/^[ \t]+/)[0]
    const direct=indent&&old.match(/^[ \t]+/)?.[0]===indent
    const simple=direct&&returns.length===1&&!body.some(l=>/^[ \t]*[^#\s][^#]*[:;][ \t]*return\b/.test(l))
    if(!n&&!simple)return
    if(!statement(old)||lines.filter(l=>l.includes(old)).length!==1)return
    const context=[lines[start],...lines.slice(Math.max(start+1,index-6),index).filter(l=>/^\s+[a-zA-Z_]\w*\s*=/.test(l)),old]
    return {old,header:simple?lines[start]:undefined,n:index+1,context:context.join('\n')}
  }
  async function trace({test,listing,base,tools,pause,remaining,cache}){
    const f=failure(test.output,base)
    if(!f)pause('The failing unittest did not identify a supported project test. Review the traceback.')
    const folders=new Map(cache?.folders||[['.',listing]])
    async function entries(parent){
      if(!folders.has(parent)){
        if(remaining()<4)pause('Allow more steps to inspect the Python package and retest.')
        const dir=await tools('list',{path:parent})
        if(!dir)return
        if(dir.truncated||!Array.isArray(dir.entries))pause('Incomplete package listing.')
        folders.set(parent,dir)
      }
      return folders.get(parent).entries
    }
    async function read(path){
      if(!safe(path)||remaining()<3)pause('Review the Python path or increase the step limit before repair.')
      const file=await tools('read',{path,count:2000})
      if(file&&(file.truncated||file.path!==path||typeof file.content!=='string'))pause('Incomplete Python source at '+path+'.')
      return file
    }
    const spec=cache?.spec.path===f.ref.path?cache.spec:await read(f.ref.path)
    if(!spec)return
    const lines=spec.content.split(/\r?\n/),index=f.ref.n-1
    if(!lines[index]?.trim())pause('The failing test line is missing.')
    let statement=lines[index].trim(), path=f.source?.path,name=f.source?.name
    if(!path){
      let target=symbols(spec.content,statement)
      if(!target){
        // A local value assigned immediately before the failing assertion.
        const prev=lines[index-1]?.match(/^\s+([A-Za-z_]\w*)\s*=\s*(.+)$/)
        if(prev&&new RegExp('\\b'+prev[1]+'\\b').test(statement)){
          statement=prev[0].trim()+' / '+statement
          target=symbols(spec.content,statement)
        }
      }
      if(!target)pause('The assertion does not isolate one imported Python function.')
      name=target.name
      const parts=target.stem.split('/'),stem=parts.pop()
      let parent='.'
      for(const dir of parts){
        const list=await entries(parent)
        if(!list)return
        if(!list.some(e=>e.directory&&e.name===dir))pause('The import is outside this Python project.')
        parent=parent==='.'?dir:parent+'/'+dir
      }
      const list=await entries(parent)
      if(!list)return
      const choices=list.filter(e=>e.directory?e.name===stem:e.name===stem+'.py')
      if(choices.length!==1)pause('Ambiguous or missing Python module. Review the import.')
      path=target.stem+(choices[0].directory?'/__init__.py':'.py')
    }
    if(!safe(path)||isTest(path)||!name)pause('Unsupported Python source path or function.')
    const file=await read(path)
    if(!file)return
    const part=locate(file.content,name,f.source?.n)
    if(!part)pause('Could not isolate one Python statement in '+path+'. Review the function before editing.')
    return {...part,spec,file,path,name,folders,statement:statement.slice(0,250),error:f.error}
  }
  // Only a single binary operation or a permutation of a simple call.
  // Rebuild the line from the source, preserving indentation and comments.
  const atom=/(?:[A-Za-z_]\w*|[0-9]+\.[0-9]*|\.[0-9]+|[0-9]+)/.source
  const binary=new RegExp('^('+atom+')[ \\t]*(\\*\\*|//|[-+*/%])[ \\t]*('+atom+')$')
  const call=new RegExp('^([A-Za-z_]\\w*)[ \\t]*\\([ \\t]*('+atom+'(?:[ \\t]*,[ \\t]*'+atom+')+)[ \\t]*\\)$')
  function statement(line){
    if(typeof line!=='string'||line.length>512||/[\r\n\u2028\u2029]/.test(line))return
    const source=line.split('#',1)[0].trimEnd()
    const m=source.match(/^[ \t]*(return[ \t]+|[A-Za-z_]\w*[ \t]*=[ \t]*)(.+)$/)
    if(!m||source.trim().length>260)return
    const target=m[1].replace(/[ \t]/g,'')
    const expr=m[2],grouped=expr.startsWith('(')&&expr.endsWith(')')
    const arithmetic=binary.exec(grouped?expr.slice(1,-1).trim():expr)
    if(arithmetic){
      const [,left,op,right]=arithmetic
      const start=source.length-expr.length+expr.indexOf(op)
      return {target,left,op,right,grouped,edit:next=>line.slice(0,start)+next+line.slice(start+op.length)}
    }
    const args=call.exec(expr)
    if(!args)return
    const values=args[2].split(/[ \t]*,[ \t]*/)
    const start=source.length-expr.length+expr.indexOf('(')+1
    const end=source.length-1
    return {target,callee:args[1],values,edit:next=>{
      let i=0
      return line.slice(0,start)+line.slice(start,end).replace(new RegExp(atom,'g'),()=>next[i++])+line.slice(end)
    }}
  }
  function operator(old){
    const part=statement(old)
    if(!part?.op)return
    return answer=>{
      const op=answer.trim().replace(/^\x60([^\x60]+)\x60$/,'$1')
      return /^(?:\*\*|\/\/|[-+*/%])$/.test(op)&&op!==part.op?part.edit(op):''
    }
  }
  // Produce the diagnosis at the same decision that rejected the edit.
  // Only original, grammar-checked tokens may appear in feedback. Rejected
  // model content can include instructions, markdown or shell commands.
  function inspect(old,answer,header){
    const original=statement(old)
    const reject=reason=>({line:'',reason})
    if(!original)return reject('The source is outside the supported statement grammar.')
    if(typeof answer!=='string'||answer.length>1024||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u2028\u2029\u202a-\u202e\u2066-\u2069]|\r(?!\n)/.test(answer))
      return reject('The reply exceeded the size limit or contained invalid characters.')
    const lines=answer.replace(/\r\n/g,'\n').replace(/^\n+|\n+$/g,'').split('\n')
    if(/^\x60{3}(?:py|python)?$/.test(lines[0])&&lines.at(-1)==='\x60\x60\x60'){
      lines.shift()
      lines.pop()
    }
    if(lines.length===2&&/^def /.test(lines[0])){
      if(!header||lines[0]!==header)return reject('The function header did not match the target. Omit the header.')
      if(!/^[ \t]+\S/.test(lines[1]))return reject('The function body lacked indentation. Omit the header.')
      lines.shift()
    }else if(lines.length===1&&original.op){
      const edit=operator(old)(lines[0])
      if(edit)return {line:edit}
      const text=lines[0].trim()
      if(/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(text))
        return reject('A numeric result was returned where an operator symbol was required.')
      if(text===original.op||text==='\x60'+original.op+'\x60')return reject('The operator was unchanged.')
    }
    if(lines.length!==1||lines[0].includes('#'))return reject('The reply included extra lines or comments.')
    const next=statement(lines[0])
    if(!next)return reject(original.op?'The calculation must contain exactly two simple operands and one operator.':
      'The replacement must use a single call with simple positional arguments.')
    if(original.target!==next.target)return reject('The assignment or return was changed.')
    if(original.op){
      if(!next.op)return reject('The reply replaced the arithmetic with a call.')
      for(const side of ['left','right']){
        if(original[side]!==next[side]){
          const token=original[side]
          return reject('The '+side+' operand changed. Keep '+(token.length<=48?'“'+token+'”':'the original token')+' exactly.')
        }
      }
      if(original.grouped!==next.grouped)return reject('The parentheses around the calculation changed.')
      if(next.op===original.op)return reject('The operator was unchanged.')
      return {line:original.edit(next.op)}
    }
    if(original.callee!==next.callee||!next.values)return reject('The original function call was replaced.')
    if([...original.values].sort().join(',')!==[...next.values].sort().join(','))
      return reject('An argument was added, removed or changed. Preserve every original argument.')
    const line=original.edit(next.values)
    if(line===old)return reject('The argument order was unchanged.')
    return {line}
  }
  function replace(old,answer,header){
    return inspect(old,answer,header).line
  }
  // All variants come from a parsed source line. A reply never contributes
  // executable text or influences tie-breaking. Bound the entire search.
  function candidates(old){
    const parsed=statement(old)
    if(!parsed)return []
    const lines=new Set()
    if(parsed.op){
      const ops=['+','-','*','/','//','%']
      if(!ops.includes(parsed.op))return []
      for(const op of ops)lines.add(parsed.edit(op))
    }else if(parsed.values.length<=3){
      function permute(prefix,left){
        if(!left.length)lines.add(parsed.edit(prefix))
        left.forEach((value,i)=>permute([...prefix,value],left.filter((_,j)=>j!==i)))
      }
      permute([],parsed.values)
    }
    lines.delete(old)
    return [...lines]
  }
  function same(a,b){
    return !!a&&!!b&&a.size===b.size&&[...a].every(([id,pass])=>b.get(id)===pass)
  }
  function select(test,lines,batch,pause){
    const parse=t=>t&&t.truncated===false&&root.ForgeUnittest.cases(t.output,t.exitCode)
    const baseline=root.ForgeUnittest.cases(test.output,test.exitCode)
    if(!baseline||test.truncated||test.exitCode!==1||batch?.exitCode!==0||batch.truncated!==false||
       !lines.length||lines.length>5||new Set(lines).size!==lines.length||
       !Array.isArray(batch.candidates)||batch.candidates.length!==lines.length||
       !same(baseline,parse(batch.baseline)))
      pause('The temporary project did not reproduce the full test results. Review the test environment.')
    const count=m=>[...m.values()].filter(Boolean).length
    const before=count(baseline)
    let best=before,index=-1,tied=false,expected
    for(let i=0;i<lines.length;i++){
      const cases=parse(batch.candidates[i])
      if(!cases||cases.size!==baseline.size||[...baseline.keys()].some(id=>!cases.has(id)))
        pause('A candidate changed the test list or returned incomplete results. No candidate selected.')
      if([...baseline].some(([id,pass])=>pass&&!cases.get(id)))continue
      const score=count(cases)
      if(score>best){
        best=score;index=i;expected=cases;tied=false
      }else if(score===best)tied=true
    }
    if(index<0)pause('No candidate improved the results while preserving every passing test.')
    if(tied)pause('Several candidates tied for the best result. Add a test that distinguishes them before editing.')
    return {line:lines[index],expected,before,best}
  }
  root.ForgePythonRepair={failure,symbols,locate,trace,operator,inspect,replace,candidates,select,same}
})(globalThis)
