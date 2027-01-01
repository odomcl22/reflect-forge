// An intentionally small, inert subset of Markdown figures. No renderer
// downloads, HTML labels, hyperlinks, directives, event handlers or SVG IDs.
(function (root) {
  'use strict'
  const escape = s => String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')
    .replace(/"/g,'&quot;').replace(/'/g,'&#39;')
  const label = (s,limit) => typeof s === 'string' && s.trim() && s.length <= limit &&
    !/[\p{Cc}\p{Cs}\u202a-\u202e\u2066-\u2069]/u.test(s)
  const px = n => Number(n.toFixed(2))
  const point = (x,y) => px(x)+','+px(y)
  const text = (x,y,s,kind='') => '<text x="'+px(x)+'" y="'+px(y)+'" class="'+kind+'">'+escape(s)+'</text>'
  const path = (d,kind) => '<path d="'+d+'" class="'+kind+'"/>'
  // Conservative advance estimates keep layout independent of the font loader.
  const advance = c => /[MW@%]/.test(c) ? 13 : /[il., :!]/.test(c) ? 5 : c.codePointAt(0)>255 ? 15 : 9
  const width = s => Array.from(s).reduce((sum,c)=>sum+advance(c),0)
  function lines(s,limit) {
    const rows = ['']
    for(const word of s.trim().split(/\s+/)) {
      const last=rows.length-1
      if(rows[last] && width(rows[last]+' '+word)>limit) rows.push('')
      else if(rows[last]) rows[last]+=' '
      for(const c of word) {
        if(width(rows.at(-1))+advance(c)>limit) rows.push('')
        rows[rows.length-1]+=c
      }
    }
    return rows
  }
  function frame(lang,body,title,w,h,drawing,summary,equivalent) {
    return '<figure class="forgeFigure"><figcaption>'+escape(title)+'</figcaption>'+
      '<div class="figureView" tabindex="0" role="region" aria-label="'+escape(title)+
      '. '+summary+' available below."><svg aria-hidden="true" focusable="false" viewBox="0 0 '+w+' '+h+
      '" style="--figure-width:'+Math.ceil(w/14*100)/100+'rem">'+drawing+'</svg></div>'+
      '<details><summary>'+summary+'</summary>'+equivalent+'</details>'+
      '<details><summary>Source</summary><section class="source"><header><bdi>'+lang+'</bdi>'+
      '<button type="button" data-action="wrapCode" aria-pressed="false" aria-label="Wrap code">Wrap</button>'+
      '<button type="button" data-action="copyCode" aria-label="Copy code">Copy</button></header>'+
      '<pre tabindex="0"><code>'+escape(body)+'</code></pre></section></details></figure>'
  }

  function chart(body) {
    let data
    try { data=JSON.parse(body) } catch { return null }
    if(!data || Object.keys(data).some(k=>!['type','title','unit','labels','values'].includes(k))) return null
    const {type,title,labels,values,unit}=data
    const bar=type==='bar'
    if((!bar && type!=='line') || !Array.isArray(labels) || !Array.isArray(values) ||
        labels.length!==values.length || labels.length<(bar?1:2) || labels.length>24 ||
        !labels.every(s=>label(s,48)) || !values.every(n=>Number.isFinite(n) && Math.abs(n)<=1e12 &&
        (n===0 || Math.abs(n)>=1e-6)) || (title!==undefined && !label(title,96)) ||
        (unit!==undefined && !label(unit,20))) return null
    const caption=(title || (bar?'Bar chart':'Line chart'))+(unit?' ('+unit+')':'')
    const min=Math.min(0,...values), max=Math.max(0,...values)
    // Always include zero. Work in integer tick indices to avoid drift.
    const rough=(max-min || 1)/4
    const magnitude=10**Math.floor(Math.log10(rough))
    const step=[1,2,5,10].find(s=>s*magnitude>=rough)*magnitude
    const low=Math.floor(min/step), high=max===min ? 1/step : Math.ceil(max/step)
    const format = n => String(Number(n.toPrecision(5)))
    const ticks=Array.from({length:high-low+1},(_,i)=>format((low+i)*step))
    const left=Math.max(...ticks.map(width))+16
    const stride=Math.max(64,Math.ceil(320/labels.length),...values.map(n=>width(format(n))+16),
      ...labels.map(s=>Math.min(144,width(s)+24)))
    const w=left+labels.length*stride+12, top=28, bottom=top+168
    const x=i=>left+stride*(i+.5)
    const y=n=>top+(bottom-top)*(high-n/step)/(high-low)
    const zero=y(0)
    let drawing=ticks.map((t,i)=>{
      const pos=y((i+low)*step)
      return path('M'+point(left,pos)+' H'+(w-12),i+low===0?'axis':'grid')+text(left-8,pos+4,t,'tick')
    }).join('')
    if(!bar) drawing+=path('M'+values.map((n,i)=>point(x(i),y(n))).join(' L'),'series')
    let rows=''
    values.forEach((n,i)=>{
      const center=x(i), end=y(n), size=Math.min(48,stride*.6)
      drawing+=bar ? '<rect class="bar" x="'+px(center-size/2)+'" y="'+px(Math.min(end,zero))+
        '" width="'+px(size)+'" height="'+px(Math.abs(zero-end))+'" rx="3"/>' :
        '<circle class="dot" cx="'+px(center)+'" cy="'+px(end)+'" r="4"/>'
      const parts=lines(labels[i],stride-24)
      drawing+=text(center,end+(n<0?18:-10),format(n),'value')+
        text(center,bottom+36,parts[0],'category')+
        (parts.length>1?text(center,bottom+52,parts[1]+(parts.length>2?'…':''),'category'):'')
      rows+='<tr><th scope="row">'+escape(labels[i])+'</th><td>'+n+'</td></tr>'
    })
    return frame('chart',body,caption,w,bottom+68,drawing,'Chart data',
      '<table><thead><tr><th scope="col">Label</th><th scope="col">'+escape(unit || 'Value')+
      '</th></tr></thead><tbody>'+rows+'</tbody></table>')
  }

  function flow(body) {
    const statements=body.split(/\r?\n/).filter(s=>!/^\s*%%(?!\{)/.test(s))
      .flatMap(s=>s.split(';')).map(s=>s.trim()).filter(Boolean)
    const header=/^(?:graph|flowchart)\s+(TD|TB|LR)$/.exec(statements.shift())
    if(!header) return null
    const nodes=new Map(), links=[]
    for(let rest of statements) {
      let previous,edge
      while(rest) {
        const id=/^[A-Za-z_](?:[a-zA-Z0-9_]|-(?!-)){0,31}/.exec(rest)?.[0]
        if(!id) return null
        rest=rest.slice(id.length).trimStart()
        const node=nodes.get(id) || {id, name:id, rank:0, next:[]}
        nodes.set(id,node)
        if(nodes.size>16) return null
        const shape=rest[0], close={'[':']','(':')','{':'}'}[shape]
        if(close) {
          const end=rest.indexOf(close,1)
          if(end<0) return null
          let name=rest.slice(1,end).trim()
          if(name.startsWith('"') && name.endsWith('"')) name=name.slice(1,-1)
          if(!label(name,56) || /[<>{}\[\]()"]/.test(name) ||
              (node.shape && (node.shape!==shape || node.name!==name))) return null
          Object.assign(node,{shape,name})
          rest=rest.slice(end+1).trimStart()
        }
        if(previous) {
          const link={from:previous,to:node,edge}
          links.push(link)
          previous.next.push(link)
          if(links.length>24) return null
        }
        if(!rest) break
        const arrow=/^(?:-->\s*(?:\|([^|]+)\|)?|--\s+([^\s<>|][^<>|]{0,19}?)\s+-->)/.exec(rest)
        if(!arrow) return null
        edge=(arrow[1] || arrow[2] || '').trim()
        if((arrow[1] || arrow[2]) && (!label(edge,20) || /[<>]/.test(edge))) return null
        previous=node
        rest=rest.slice(arrow[0].length).trimStart()
        if(!rest) return null
      }
    }
    if(!nodes.size) return null
    return diagram(body,[...nodes.values()],links,header[1]==='LR')
  }

  function diagram(body,nodes,links,horizontal) {
    // Rank the DAG left after removing DFS back edges. Loops and long
    // connections travel outside the node area in their own lanes.
    const order=[]
    function visit(node) {
      if(node.seen) return
      node.seen=true
      node.next.forEach(link=>visit(link.to))
      order.unshift(node)
    }
    nodes.forEach(visit)
    order.forEach((node,i)=>node.next.forEach(({to})=>{
      if(order.indexOf(to)>i) to.rank=Math.max(to.rank,node.rank+1)
    }))
    const ranks=[]
    for(const node of nodes) {
      const rows=lines(node.name,144), scale=node.shape==='{'?2:1
      const w=Math.max(80,Math.max(...rows.map(width))+24)*scale, h=(rows.length*20+20)*scale
      Object.assign(node,{rows,w,h,length:horizontal?w:h,breadth:horizontal?h:w})
      const rank=ranks[node.rank] ||= []
      rank.push(node)
    }
    const span=rank=>rank.reduce((n,node)=>n+node.breadth+32,-32)
    const padding=horizontal?0:Math.max(0,...links.map(l=>width(l.edge)/2-48))
    let across=Math.max(...ranks.map(span))+padding*2, along=0
    for(const rank of ranks) {
      const extent=Math.max(...rank.map(node=>node.length))
      let offset=(across-span(rank))/2
      for(const node of rank) {
        node.u=along+extent/2
        node.v=offset+node.breadth/2
        node.start=along
        node.end=along+extent
        offset+=node.breadth+32
      }
      along+=extent+Math.max(56,...rank.flatMap(node=>node.next.map(l=>horizontal?width(l.edge)+32:56)))
    }
    // Compute in flow-relative coordinates and transpose for vertical graphs.
    const xy=(u,v)=>horizontal?[u+24,v+24]:[v+24,u+24]
    const p=(u,v)=>point(...xy(u,v))
    let arrows='',captions='',shapes=''
    for(const {from,to,edge} of links) {
      const start=from.u+from.length/2, end=to.u-to.length/2
      let u=(from.end+to.start)/2, v=(from.v+to.v)/2
      let d='M'+p(start,from.v)
      if(to.rank===from.rank+1) {
        d+=' L'+p(from.end,from.v)+' C'+p(u,from.v)+' '+p(u,to.v)+' '+p(to.start-8,to.v)
      } else {
        const lane=horizontal ? 16 : width(edge)/2+16
        u=(from.end+to.start)/2
        v=across+lane
        across+=lane*2
        d+=' L'+p(from.end+16,from.v)+' '+p(from.end+16,v)+' '+p(to.start-16,v)+' '+p(to.start-16,to.v)
      }
      arrows+=path(d+' L'+p(end-8,to.v),'connector')+
        path('M'+p(end,to.v)+' L'+p(end-9,to.v-5)+' '+p(end-9,to.v+5)+' Z','arrow')
      if(edge) {
        const [x,y]=xy(u,v)
        captions+=text(x,y+4,edge,'edge')
      }
    }
    for(const node of nodes) {
      const [x,y]=xy(node.u,node.v), a=node.w/2, b=node.h/2
      shapes+=node.shape==='{' ?
        path('M'+point(x-a,y)+' L'+point(x,y-b)+' '+point(x+a,y)+' '+point(x,y+b)+' Z','decision') :
        '<rect class="node" x="'+(x-a)+'" y="'+(y-b)+'" width="'+node.w+'" height="'+node.h+
          '" rx="'+(node.shape==='('?b:6)+'"/>'
      node.rows.forEach((row,i)=>{shapes+=text(x,y+4+(i-(node.rows.length-1)/2)*20,row)})
    }
    const [w,h]=xy(ranks.at(-1)[0].end+24,across+24)
    const list=nodes.map(node=>{
      const targets=node.next.map(({to,edge})=>(edge?escape(edge)+' → ':'')+escape(to.name))
      return '<li><strong>'+escape(node.name)+'</strong>'+(node.shape==='{'?' (decision)':'')+
        (targets.length?' leads to '+targets.join(', '):'')+'</li>'
    }).join('')
    return frame('mermaid',body,'Flowchart',w,h,arrows+captions+shapes,'Nodes and connections','<ul>'+list+'</ul>')
  }

  root.forgeFigure = function (lang,body) {
    if(typeof lang!=='string' || typeof body!=='string' || !body || body.length>8192) return null
    switch(lang.toLowerCase()) {
      case 'mermaid': return flow(body)
      case 'chart': return chart(body)
      default: return null
    }
  }
})(globalThis)
