// Python unittest discovery with -v. Never infer individual results from
// the summary alone. A partial or unsupported run has no trusted score.
(function(root){
  'use strict'
  // A verbose doctest writes to stdout. unittest writes to stderr. When a
  // pipe flushes, a complete secondary report may precede or follow the suite.
  // Accept only an independently consistent success block, never loose output.
  function splitReports(value){
    const lines=value.split('\n'),body=[]
    for(let i=0;i<lines.length;){
      if(lines[i]!=='Trying:'){body.push(lines[i++]);continue}
      let tries=0
      const indented=()=>{
        const start=i
        while(lines[i]?.startsWith('    '))i++
        return i>start
      }
      while(lines[i]==='Trying:'){
        i++
        if(!indented())return
        const expected=lines[i++]
        if(expected!=='Expecting nothing'&&(expected!=='Expecting:'||!indented()))return
        if(lines[i++]!=='ok')return
        tries++
      }
      const empty=lines[i]?.match(/^(\d+) items? had no tests:$/)
      if(empty){
        i++
        for(let j=0;j<+empty[1];j++)if(!/^    [\w.]+$/.test(lines[i++]))return
      }
      const passed=lines[i++]?.match(/^(\d+) items? passed all tests:$/)
      if(!passed||!+passed[1])return
      let total=0
      for(let j=0;j<+passed[1];j++){
        const item=lines[i++]?.match(/^ *(\d+) tests? in [\w.]+$/)
        if(!item||!+item[1])return
        total+=+item[1]
      }
      const summary=lines[i++]?.match(/^(\d+) tests? in (\d+) items?\.$/)
      if(!summary||total!==tries||+summary[1]!==tries||
         +summary[2]!==+passed[1]+Number(empty?.[1]||0)||
         lines[i++]!==tries+' passed and 0 failed.'||lines[i++]!=='Test passed.')return
    }
    return body.join('\n').trimEnd()
  }
  function cases(text,exit){
    if(typeof text!=='string'||![0,1].includes(exit))return
    const raw=text.replace(/\x1b\[[0-9;]*m/g,'').replace(/\r\n/g,'\n').trimEnd()
    const log=splitReports(raw)
    if(!log)return
    if(/^\[truncated\]$|^Exit \d+ · Output truncated$/m.test(log))return
    const summaries=[...log.matchAll(/^Ran (\d{1,8}) tests? in \d+(?:\.\d+)?s$/gm)]
    if(summaries.length!==1)return
    const [footer]=summaries,count=+footer[1]
    const end=log.slice(footer.index+footer[0].length).trim().match(/^(OK|FAILED \(([^()\n]+)\))(?:\n+Exit (\d+))?$/)
    if(!count||!end||Number(end[1]!=='OK')!==exit||end[3]!=null&&+end[3]!==exit)return
    const expected={failures:0,errors:0}
    if(exit)for(const item of end[2].split(', ')){
      const pair=item.match(/^(failures|errors)=([1-9]\d{0,7})$/)
      if(!pair||expected[pair[1]])return
      expected[pair[1]]=+pair[2]
    }
    const names=new Map()
    // CPython can put the first line of the docstring on its own line
    // before the outcome. Ignore the repeated names in the tracebacks.
    const lines=log.slice(0,footer.index).split('\n')
    for(let i=0;i<lines.length;i++){
      const line=lines[i].trimEnd()
      if(/^[-=]{5,}$/.test(line))break
      if(!line)continue
      const entry=line.match(/^(\w+) \(([\w.]+)\)(?: (.+))?$/)
      if(!entry)return
      const [,method,owner,status]=entry
      const label=status??lines[++i]
      if(!status&&/^\w+ \([\w.]+\)/.test(label))return
      const result=label?.match(/^(?:.* )?\.\.\. (ok|FAIL|ERROR)$/)
      if(!result)return
      // Python 3.9 prints the class. Newer releases include the method.
      const id=owner.endsWith('.'+method)?owner:owner+'.'+method
      if(names.has(id))return
      names.set(id,result[1]==='ok')
      if(result[1]==='FAIL')expected.failures--
      if(result[1]==='ERROR')expected.errors--
    }
    if(names.size===count&&!expected.failures&&!expected.errors)return names
  }
  root.ForgeUnittest={cases}
})(globalThis)
