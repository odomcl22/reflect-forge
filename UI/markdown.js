// Parse text, never generated HTML. References have no href or automatic load.
(function (root) {
  const escape = s => s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')
  const attribute = s => escape(s).replace(/"/g,'&quot;').replace(/'/g,'&#39;')
  function reference(raw,label) {
    if(raw.length>4096 || !/^https:\/\/[^/?#]/i.test(raw) ||
       /[\s\p{Cc}\p{Cf}\p{Cs}<>"\\]/u.test(raw) || raw.slice(8).split(/[/?#]/,1)[0].includes('@'))return
    let url
    try{url=new URL(raw)}catch{return}
    if(url.protocol!=='https:' || !url.hostname || url.port==='0' || url.username || url.password || url.href.length>4096)return
    // Display exactly the canonical address that will be reviewed, including
    // the ASCII hostname. Keep model-provided labels in a separate bidi run.
    const name=label && label!==raw ? '<bdi>'+escape(label)+'</bdi> ' : ''
    return '<button type="button" class="readingLink" data-action="openReference" data-url="'+attribute(url.href)+'">'+
      name+'<bdi dir="ltr">'+escape(url.href)+'</bdi><span aria-hidden="true"> ↗</span></button>'
  }
  function inline(s,nested=false) {
    const tokens=/\x60([^\x60\n]+)\x60|!?\[([^\[\]\n]*)\]\(((?:[^()\s]|\([^()\s]*\))*)\)|<(https:\/\/[^<>\s]+)>|<[^<>\n]*>|\bhttps:\/\/[^\s<>"\x60]+|\*\*([^*\n]+)\*\*|\*([^*\n]+)\*|~~([^~\n]+)~~/gi
    let out='',start=0
    for(const match of s.matchAll(tokens)){
      const [token,code,label,target,auto,bold,italic,deleted]=match
      out+=escape(s.slice(start,match.index))
      start=match.index+token.length
      let html
      if(code)html='<code>'+escape(code)+'</code>'
      else if(label!==undefined){
        if(!token.startsWith('!'))html=reference(target,label)
      }else if(auto)html=reference(auto)
      else if(bold||italic||deleted){
        const tag=bold?'strong':italic?'em':'del',text=bold||italic||deleted
        html='<'+tag+'>'+(nested?escape(text):inline(text,true))+'</'+tag+'>'
      }else if(/^https:/i.test(token) && (!match.index || /[\s(\[“‘]/.test(s[match.index-1])) &&
               s.slice(Math.max(0,match.index-2),match.index)!==']('){
        let raw=token.replace(/[.,!;:?'"’”]+$/,'')
        if(raw.endsWith(')') && raw.split(')').length>raw.split('(').length)raw=raw.slice(0,-1)
        const link=reference(raw)
        if(link)html=link+escape(token.slice(raw.length))
      }
      out+=html||escape(token)
    }
    return out+escape(s.slice(start))
  }
  function highlight(s,language){
    if(!/^(jsx?|tsx?|javascript|typescript|swift|html|css|python|py|json|sh|bash|java|c\+\+|lua|rust|go)$/i.test(language))return escape(s)
    const re=/(\/\/[^\n]*|#[^\n]*)|("(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')|\b(const|let|var|function|return|if|else|class|def|import|from|for|in|while|async|await|func|true|false|null|new|export|struct|public|private|switch|case|break|void|yield|local|end|do|try|catch|throw|\d+)\b/g
    return escape(s).replace(re,(m,comment,str)=>'<span class="'+(comment?'comment':str?'string':'keyword')+'">'+m+'</span>')
  }
  function source(lang,body,closed){
    if(closed && /^(mermaid|chart)$/i.test(lang)){
      try{
        const figure=root.forgeFigure?.(lang,body)
        if(typeof figure==='string' && figure)return figure
      }catch{/* Preserve the original code if the diagram cannot render. */}
    }
    return '<section class="source"><header><bdi>'+escape(lang||'Code')+'</bdi>'+
      '<button type="button" data-action="wrapCode" aria-pressed="false" aria-label="Wrap code">Wrap</button>'+
      '<button type="button" data-action="copyCode" aria-label="Copy code">Copy</button></header>'+
      '<pre tabindex="0"><code>'+highlight(body,lang)+'</code></pre></section>'
  }
  function listContent(text){
    const task=text.match(/^\[([ xX])\]\s+(.+)$/)
    if(!task)return '<li>'+inline(text)
    const done=task[1]!==' '
    return '<li class="readingTask"><svg role="img" aria-label="'+(done?'Complete':'Incomplete')+
      '" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6">'+
      '<rect x="2" y="2" width="16" height="16" rx="5"/>'+
      (done?'<path d="m6 10 3 3 5-6" stroke-linecap="round" stroke-linejoin="round"/>':'')+
      '</svg>'+inline(task[2])
  }
  const item=/^([ \t]*)(?:([-+*])|(\d{1,9})[.)])\s+(.+)$/
  function list(lines,i,out,depth=0){
    const first=lines[i].match(item),tag=first[2]?'ul':'ol'
    out.push('<'+tag+(first[3]?' start="'+Number(first[3])+'"':'')+' role="list">')
    while(i<lines.length){
      const li=lines[i].match(item)
      if(!li || li[1].length!==first[1].length || !!first[2]!==!!li[2])break
      i++
      out.push(listContent(li[4]))
      while(i<lines.length && depth<8){
        const child=lines[i].match(item)
        if(!child || child[1].length<=first[1].length)break
        i=list(lines,i,out,depth+1)
      }
      out.push('</li>')
    }
    out.push('</'+tag+'>')
    return i
  }
  function cells(line){
    const row=line.trim(),values=['']
    // Protect literal pipes in code and escaped text before splitting columns.
    for(const part of row.split(/(\x60[^\x60]+\x60|\\\||\|)/)){
      if(part==='|')values.push('')
      else values[values.length-1]+=part==='\\|'?'|':part
      if(values.length>34)return []
    }
    if(row.startsWith('|'))values.shift()
    if(!values.at(-1))values.pop()
    return values.map(s=>s.trim())
  }
  function tableHeader(lines,i){
    const divider=lines[i+1]
    if(!divider?.includes('|') || !lines[i].includes('|') || !/^[\s:|\-]+$/.test(divider))return
    const rules=cells(divider),headers=cells(lines[i])
    if(!headers.length || headers.length>32 || headers.length!==rules.length || !rules.every(rule=>/^:?-{3,}:?$/.test(rule)))return
    const align=rules.map(rule=>rule.endsWith(':')?(rule.startsWith(':')?'center':'right'):'left')
    return {headers,align}
  }
  function table(lines,i,{headers,align}){
    function row(values,tag){
      return '<tr>'+values.map((text,n)=>'<'+tag+(tag==='th'?' scope="col"':'')+' class="cell-'+
        align[n]+'">'+inline(text)+'</'+tag+'>').join('')+'</tr>'
    }
    const body=[]
    while(i<lines.length && lines[i].includes('|') && !fence.test(lines[i]) && !block.test(lines[i]) && !item.test(lines[i])){
      const values=cells(lines[i])
      if(values.length!==headers.length)break
      body.push(row(values,'td'));i++
    }
    return {next:i,html:'<div class="readingTable" role="region" aria-label="Scrollable table" tabindex="0">'+
      '<table><thead>'+row(headers,'th')+'</thead><tbody>'+body.join('')+'</tbody></table></div>'}
  }
  const fence=/^ {0,3}(\x60{3,}|~{3,})(.*)$/
  const block=/^\s*(?:$|#{1,6} |>|---+$)/
  root.markup=function(text){
    const lines=text.replace(/\r\n?/g,'\n').split('\n'),out=[]
    for(let i=0;i<lines.length;){
      const line=lines[i++],open=line.match(fence)
      if(!line.trim())continue
      if(open){
        const lang=open[2].trim().split(/\s+/)[0].slice(0,32)
        const close=new RegExp('^ {0,3}'+open[1][0]+'{'+open[1].length+',}\\s*$')
        const body=[]
        while(i<lines.length&&!close.test(lines[i]))body.push(lines[i++])
        const closed=i<lines.length
        if(closed)i++
        out.push(source(lang,body.join('\n'),closed))
      }else if(item.test(line)){
        i=list(lines,i-1,out)
      }else if(/^#{1,6} /.test(line)){
        const n=Math.min(6,line.indexOf(' ')+1)
        out.push('<h'+n+'>'+inline(line.slice(line.indexOf(' ')+1))+'</h'+n+'>')
      }else if(/^>/.test(line)){
        const quote=[line.slice(1).trimStart()]
        while(i<lines.length && /^>/.test(lines[i]))quote.push(lines[i++].slice(1).trimStart())
        out.push('<blockquote>'+quote.join('\n').split(/\n{2,}/).map(p=>
          '<p>'+p.split('\n').map(line=>inline(line)).join('<br>')+'</p>').join('')+'</blockquote>')
      }else if(/^---+$/.test(line))out.push('<hr>')
      else{
        const header=tableHeader(lines,i-1)
        if(header){
          const grid=table(lines,i+1,header)
          out.push(grid.html);i=grid.next;continue
        }
        const paragraph=[line]
        while(i<lines.length&&!fence.test(lines[i])&&!item.test(lines[i])&&!block.test(lines[i])&&!tableHeader(lines,i))paragraph.push(lines[i++])
        out.push('<p>'+paragraph.map(line=>inline(line)).join('<br>')+'</p>')
      }
    }
    return out.join('')
  }
})(globalThis)
