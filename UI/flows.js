/* The graph is a single directed path. Position affects the drawing only.
   Each processing node owns its permission mode and one outgoing link. */
(function (root) {
  'use strict'
  const W = 194, H = 122, maxSteps = 8, maxFlows = 48
  const roles = {
    task:     ['Task',     '',      'edit',   '#9ce7d2', 'Choose a goal for the flow.'],
    planner:  ['Planner',  'Plan',  'plan',   '#b8b5fb', 'Read the relevant files. Outline the smallest change that meets the goal and how to verify it.'],
    analyst:  ['Analyst',  'Plan',  'search', '#a5cffb', 'Trace the behavior through the project. Cite the files involved, constraints and any uncertainties.'],
    coder:    ['Coder',    'Agent', 'code',   '#87e7bd', 'Implement the plan with focused edits. Request approval for changes and checks, then report what passed.'],
    reviewer: ['Reviewer', 'Plan',  'review', '#f3c597', 'Review the changes for regressions and missing tests. Cite specific files and list outstanding issues.'],
    writer:   ['Writer',   'Chat',  'file',   '#dfb4e7', 'Summarize the work in plain language. Distinguish verified results from assumptions.'],
    custom:   ['Custom',   'Chat',  'agent',  '#a9c4d9', 'Answer the task using the previous step’s findings.'],
    output:   ['Output',   '',      'flag',   '#9ce7d2', 'Deliver the final answer to your session.']
  }
  const modes = {
    Chat:'Answer using the conversation. No tools.',
    Plan:'Inspect files and Git changes with read-only tools.',
    Agent:'Inspect files and request approval for edits and commands.'
  }
  const step = n => n.type !== 'task' && n.type !== 'output'
  const uid = () => root.crypto?.randomUUID?.() || Date.now().toString(36) + Math.random().toString(36).slice(2)
  const clone = value => JSON.parse(JSON.stringify(value))
  const byId = (flow,id) => flow.nodes.find(n => n.id === id)
  const start = flow => flow.nodes.find(n => n.type === 'task')
  const limit = (x,min,max) => Math.min(max,Math.max(min,x))
  const makeNode = type => ({id:uid(), type, name:roles[type][0], mode:roles[type][1],
    instructions:type === 'task' ? '' : roles[type][4], next:'', x:0, y:0})
  function chain(name,task,steps) {
    const flow = {id:uid(),name,nodes:[makeNode('task'),...steps,makeNode('output')]}
    start(flow).instructions = task
    flow.nodes.forEach((node,i) => node.next = flow.nodes[i+1]?.id || '')
    arrange(flow)
    return flow
  }
  function makeFlow(starter) {
    if (!starter) return chain('Untitled flow','',[makeNode('custom')])
    return chain('Feature delivery','Find one small usability improvement in this project, propose a focused change and review the result.',
      ['planner','coder','reviewer'].map(makeNode))
  }
  function makeGameQA() {
    return chain('Game QA','Run the tests on the browser game in index.html. Report what works and what still needs a playthrough.',[
      {...makeNode('analyst'),name:'Inspect',
        instructions:'Read index.html. Identify the controls, scoring rules and restart behavior in the source. Note anything missing. Keep this handoff short.'},
      {...makeNode('custom'),name:'Test',mode:'Agent',
        instructions:'Request the built-in game check with {"tool":"gameCheck","args":{"path":"index.html"}}. Avoid shell commands and edits. Report the rendering, input and error evidence. Include the controls and scoring rules from Inspect.'},
      {...makeNode('writer'),name:'Report',
        instructions:'Use the recorded result to say whether the browser check passed, failed or never ran. Distinguish observations from source findings. Give short manual steps to verify movement, scoring and restart.'}
    ])
  }
  function ordered(flow) {
    const path = []
    let n = start(flow)
    while (n && !path.includes(n)) { path.push(n); n = byId(flow,n.next) }
    return path
  }
  function arrange(flow) {
    const path = ordered(flow)
    const all = path.concat(flow.nodes.filter(n => !path.includes(n)))
    all.forEach((n,i) => {
      const row = Math.floor(i/3), cols = Math.min(all.length - row*3,3)
      const x = row%2 ? cols-1-i%3 : i%3
      n.x = (x+(3-cols)/2)*266
      n.y = row*218 + (cols === 3 ? (x === 1 ? 48 : 0) : x*28)
    })
  }
  function connect(flow,a,b) {
    const source = byId(flow,a), target = byId(flow,b)
    if (!source || source.type === 'output' || (b && (!target || target.type === 'task'))) return 'Choose an output and an input.'
    if (target) {
      const seen = new Set([a])
      for (let n = target; n; n = byId(flow,n.next)) {
        if (seen.has(n.id)) return 'This connection would create a loop.'
        seen.add(n.id)
      }
      for (const n of flow.nodes) if (n.next === b) n.next = ''
    }
    source.next = b || ''
    return ''
  }
  function insert(flow,after,type) {
    if (!roles[type] || !step({type}) || flow.nodes.length >= maxSteps+2) return
    let prev = byId(flow,after)
    if (prev?.type === 'output') prev = flow.nodes.find(n => n.next === after)
    prev ||= start(flow)
    const n = makeNode(type)
    n.next = prev.next
    prev.next = n.id
    flow.nodes.push(n)
    arrange(flow)
    return n
  }
  function remove(flow,n) {
    if (!step(n) || flow.nodes.length <= 3) return
    const prev = flow.nodes.find(other => other.next === n.id)
    if (prev) prev.next = n.next
    flow.nodes = flow.nodes.filter(other => other !== n)
    return prev || start(flow)
  }
  function move(flow,n,delta) {
    const path = ordered(flow), i = path.indexOf(n), j = i+delta
    if (path.length !== flow.nodes.length || !step(n) || j < 1 || j >= path.length-1) return
    ;[path[i],path[j]] = [path[j],path[i]]
    path.forEach((node,k) => node.next = path[k+1]?.id || '')
    arrange(flow)
  }
  function compile(flow) {
    const path = ordered(flow)
    if (path.length !== flow.nodes.length || path.at(-1)?.type !== 'output' || path.at(-1).next)
      throw Error('Connect every step in one path from Task to Output.')
    if (!flow.name.trim()) throw Error('Name this flow in the Task panel.')
    const task = path[0].instructions.trim(), steps = path.filter(step)
    if (!task) throw Error('Describe the task before running.')
    if (!steps.length || steps.length > maxSteps) throw Error('Use 1 to 8 steps.')
    if (steps.some(n => !n.name.trim() || !n.instructions.trim() || !Object.hasOwn(modes,n.mode)))
      throw Error('Give every step a name, mode and instructions.')
    return {name:flow.name.trim(), task, steps:steps.map(n => ({
      name:n.name.trim(), mode:n.mode, instructions:n.instructions.trim(), ...(n.skill?{skill:n.skill}:{})
    }))}
  }
  // Bind names, never executable code or a persisted authorization. Resolve again
  // before resuming a flow, so a disabled provider cannot silently run.
  function resolveSkills(plan,expand,from=0) {
    return plan.steps.map((node,index)=>{
      if(index<from||!node.skill)return node
      const skill=expand(node.skill)
      if(node.mode!==skill.mode)throw Error(node.name+' needs '+skill.mode+' mode for /'+node.skill+'. Choose that mode or unlink the skill.')
      return {...node,instructions:node.instructions+'\n\nSkill /'+node.skill+'\n'+skill.text}
    })
  }
  // Rebuild links through the same cycle guard used by the editor. Never
  // interpolate persisted ids, modes or coordinates without checking them.
  function restore(saved) {
    const result = [], validId = id => typeof id === 'string' && /^[a-zA-Z0-9_-]{1,80}$/.test(id)
    for (const raw of Array.isArray(saved) ? saved.slice(0,maxFlows) : []) {
      if (!validId(raw?.id) || result.some(f => f.id === raw.id) || !Array.isArray(raw.nodes) ||
          raw.nodes.length < 3 || raw.nodes.length > maxSteps+2) continue
      const flow = {id:raw.id,name:String(raw.name ?? '').slice(0,64),nodes:[]}
      for (const n of raw.nodes) {
        if (!validId(n?.id) || byId(flow,n.id) || typeof n.type!=='string' || !Object.hasOwn(roles,n.type)) continue
        const node = makeNode(n.type)
        node.id = n.id
        if (step(node)) {
          node.name = String(n.name ?? '').slice(0,40)
          node.mode = typeof n.mode==='string' && Object.hasOwn(modes,n.mode) ? n.mode : 'Chat'
          if(typeof n.skill==='string' && /^[a-z][a-z0-9-]{0,31}$/.test(n.skill))node.skill=n.skill
        }
        if (node.type !== 'output') node.instructions = String(n.instructions ?? '').slice(0,6000)
        for (const key of ['x','y']) node[key] = Number.isFinite(n[key]) ? limit(n[key],-5000,5000) : 0
        flow.nodes.push(node)
      }
      if (flow.nodes.length !== raw.nodes.length ||
          ['task','output'].some(type => flow.nodes.filter(n => n.type === type).length !== 1)) continue
      for (const n of raw.nodes) if (validId(n.next)) connect(flow,n.id,n.next)
      result.push(flow)
    }
    return result.length ? result : [makeFlow(true)]
  }
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = {makeFlow,makeGameQA,ordered,connect,insert,remove,move,compile,restore,resolveSkills}
    return
  }

  const shapes = {
    flow:'M3 3h6v6H3zM15 15h6v6h-6zM9 6h6q3 0 3 3v6M6 9v6q0 3 3 3h6',
    code:'M7 6l-6 6 6 6M17 6l6 6-6 6M14 3l-4 18',
    review:'M12 2l8 3v7q0 6-8 10-8-4-8-10V5zM8 12l3 3 5-6',
    flag:'M5 22V4q3-3 7 0t8 0v10q-4 3-8 0t-7 0',
    fit:'M3 9V3h6m6 0h6v6m0 6v6h-6m-6 0H3v-6',
    arrange:'M2 4h7v6H2zM15 4h7v6h-7zM8 15h8v6H8zM9 7h6m-3 0v8',
    play:'M6 4v16l14-8z', minus:'M5 12h14',
    up:'M5 15l7-7 7 7',side:'M3 4h18v16H3zM14 4v16',
    unlink:'M5 12l-2 2a5 5 0 0 0 7 7l2-2m0-14 2-2a5 5 0 0 1 7 7l-2 2M3 3l18 18'
  }
  const pic = name => shapes[name] ? '<svg viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" fill="'+(name==='play'?'currentColor':'none')+'" aria-hidden="true"><path d="'+shapes[name]+'"/></svg>' : icon(name)
  const button = (action,img,label,title=label,value='') =>
    '<button type="button" data-f="'+action+'" data-v="'+value+'" title="'+esc(title)+'" aria-label="'+esc(title)+'">'+
    (img?pic(img):'')+(label?'<span>'+esc(label)+'</span>':'')+'</button>'
  const badge = type => '<span class="rf-badge" style="--tone:'+roles[type][3]+'">'+pic(roles[type][2])+'</span>'
  const vec = {L:[-1,0],R:[1,0],T:[0,-1],B:[0,1]}
  const opposite = {L:'R',R:'L',T:'B',B:'T'}
  function side(from,to) {
    const dx=to.x-from.x, dy=to.y-from.y
    return Math.abs(dy) > Math.abs(dx)*0.82 ? (dy>0?'B':'T') : (dx>0?'R':'L')
  }
  const port = (n,s) => [n.x + W*(1+vec[s][0])/2, n.y + H*(1+vec[s][1])/2]
  function curve([x,y],s,[a,b],t) {
    const offset = limit(Math.hypot(x-a,y-b)*.46,36,142)
    const u=x+vec[s][0]*offset,v=y+vec[s][1]*offset,w=a+vec[t][0]*offset,h=b+vec[t][1]*offset
    const angle=Math.atan2(b+h-v-y,a+w-u-x)*180/Math.PI
    return {d:'M'+x+' '+y+' C'+u+' '+v+' '+w+' '+h+' '+a+' '+b,
      mid:'translate('+((x+3*u+3*w+a)/8)+' '+((y+3*v+3*h+b)/8)+') rotate('+angle+')'}
  }

  let teardown
  function open({flows:stored,onSave,onRun,onClose,skills=[],expand}) {
    teardown?.()
    const host = document.getElementById('flowHost')
    const q = selector => host.querySelector(selector)
    const flows = restore(stored)
    let flow = flows[0], selected = start(flow), wire, drag, menu, timer, noticeTimer, dirty=false
    let details = host.parentElement.clientWidth >= 850, view={x:0,y:0,z:1}
    host.hidden=false
    host.tabIndex=-1
    host.innerHTML = '<div class="rf-bar">'+
      '<button data-f="library" aria-label="Saved flows" title="Saved flows">'+pic('flow')+'<b class="truncate"></b>'+pic('down')+'</button>'+
      '<div class="spacer"></div>'+button('add','plus','Add step')+button('arrange','arrange','','Arrange steps')+
      button('details','side','','Toggle inspector')+'<i></i>'+button('run','play','Run flow')+button('close','x','','Close builder')+
      '</div><div class="rf-area"><div class="rf-board"><div class="rf-surface" tabindex="0" aria-label="Flow canvas">'+
      '<div class="rf-world"></div></div><div class="rf-controls">'+button('out','minus','','Zoom out')+button('zoom','','100%','Reset zoom')+
      button('in','plus','','Zoom in')+button('fit','fit','','Fit to window')+'</div><div class="rf-state"></div>'+
      '<div class="rf-notice" role="status" hidden></div></div><aside class="rf-editor"></aside></div>'+
      '<div class="rf-menu" hidden></div>'
    const surface=q('.rf-surface'),world=q('.rf-world'),editor=q('.rf-editor'),popup=q('.rf-menu'),notice=q('.rf-notice')
    const events = new AbortController()
    const listen = (el,name,fn,options={}) => el.addEventListener(name,fn,{...options,signal:events.signal})
    function message(text) {
      clearTimeout(noticeTimer)
      notice.textContent=text
      notice.hidden=!text
      if (text) noticeTimer=setTimeout(()=>notice.hidden=true,3600)
    }
    function flush() {
      clearTimeout(timer)
      if (!dirty) return
      dirty=false
      onSave?.(clone(flows))
    }
    function changed() {
      dirty=true
      clearTimeout(timer)
      timer=setTimeout(flush,340)
    }
    function transform() {
      world.style.transform='translate('+view.x+'px,'+view.y+'px) scale('+view.z+')'
      surface.style.backgroundPosition=view.x+'px '+view.y+'px'
      surface.style.backgroundSize=(22*view.z)+'px '+(22*view.z)+'px'
      q('[data-f="zoom"] span').textContent=Math.round(view.z*100)+'%'
    }
    function reveal() {
      if (details && host.clientWidth<850) {
        const width=surface.clientWidth-editor.offsetWidth
        const x=selected.x*view.z+view.x
        view.x+=limit(x,20,width-W*view.z-20)-x
      }
      transform()
    }
    function fit() {
      const xs=flow.nodes.map(n=>n.x),ys=flow.nodes.map(n=>n.y)
      const x=Math.min(...xs),y=Math.min(...ys),w=Math.max(...xs)+W-x,h=Math.max(...ys)+H-y
      const sw=surface.clientWidth,sh=surface.clientHeight-38
      view.z=limit(Math.min((sw-64)/w,(sh-58)/h),.28,1.15)
      view.x=(sw-w*view.z)/2-x*view.z
      view.y=(sh-h*view.z)/2-y*view.z
      reveal()
    }
    function zoom(scale,x=surface.clientWidth/2,y=surface.clientHeight/2) {
      const z=limit(scale,.24,2)
      view.x=x-(x-view.x)*z/view.z
      view.y=y-(y-view.y)*z/view.z
      view.z=z
      transform()
    }
    function draw() {
      const path=ordered(flow), sides=Object.create(null), complete=path.length===flow.nodes.length
      let svg='',html=''
      for (const n of flow.nodes) {
        const prev=flow.nodes.find(a=>a.next===n.id), next=byId(flow,n.next)
        let input=prev?side(n,prev):'L', output=next?side(n,next):'R'
        if (input===output) { if (!prev) input=opposite[output]; else output=opposite[input] }
        sides[n.id]={input,output}
      }
      for (const n of flow.nodes) {
        const target=byId(flow,n.next), {input,output}=sides[n.id], active=selected===n
        const tone=roles[n.type][3],index=path.indexOf(n)
        if (target) {
          const end=sides[target.id].input
          const {d,mid}=curve(port(n,output),output,port(target,end),end)
          const gradient='rfG'+n.id
          svg+='<defs><linearGradient id="'+gradient+'" gradientUnits="userSpaceOnUse" x1="'+n.x+'" y1="'+n.y+'" x2="'+target.x+'" y2="'+target.y+'">'+
            '<stop stop-color="'+tone+'"/><stop offset="1" stop-color="'+roles[target.type][3]+'"/></linearGradient></defs>'+
            '<g data-link="'+n.id+'"><path class="rf-edge" d="'+d+'" stroke="url(#'+gradient+')"/>'+
            '<path class="rf-direction" transform="'+mid+'" d="M-4 -5 1 0l-5 5"/>'+
            '<path class="rf-hit" d="'+d+'"/><title>Disconnect '+esc(n.name)+' from '+esc(target.name)+'</title></g>'
        }
        const socket=(type,place) => '<button data-port="'+type+'" class="rf-port rf-'+place+' rf-'+type+'" aria-label="'+type+' of '+esc(n.name)+'" title="'+
          (type==='output'?'Drag or click to connect':'Connect an output here')+'"></button>'
        const tag = n.type==='task'?'Start':n.type==='output'?'Finish':n.mode
        const sub = n.instructions.trim() || (n.type==='task'?'Describe the task…':'Add instructions…')
        html+='<div class="rf-node'+(active?' rf-active':'')+(wire?.n===n?' rf-source':'')+'" style="left:'+n.x+'px;top:'+n.y+'px;--tone:'+tone+'" data-node="'+n.id+'">'+
          '<button class="rf-card" aria-pressed="'+active+'" aria-label="Edit '+esc(n.name)+'">'+
          '<span class="rf-row">'+badge(n.type)+'<b class="truncate">'+esc(n.name||'Unnamed step')+'</b>'+
          '<small>'+esc(tag)+'</small></span><span class="rf-preview">'+esc(sub)+'</span>'+
          (step(n)?'<span class="rf-number">'+(index>0?'0'+index:'—')+'</span>':'')+'</button>'+
          (n.type!=='task'?socket('input',input):'')+(n.type!=='output'?socket('output',output):'')+'</div>'
      }
      if (wire?.p) {
        const s=sides[wire.n.id][wire.kind]
        svg+='<path class="rf-draft" d="'+curve(port(wire.n,s),s,wire.p,opposite[s]).d+'"/>'
      }
      world.classList.toggle('rf-wiring',!!wire)
      world.innerHTML='<svg class="rf-wires" aria-hidden="true">'+svg+'</svg>'+html
      q('.rf-state').innerHTML=wire?'Select the other end · Esc to cancel':
        (complete?pic('check')+(flow.nodes.length-2)+(flow.nodes.length===3?' step':' steps'):'Connect missing steps')
      q('.rf-state').classList.toggle('rf-alert',!complete&&!wire)
      q('[data-f="library"] b').textContent=flow.name.trim()||'Untitled flow'
    }
    function inspect() {
      editor.hidden=!details
      q('[data-f="details"]').classList.toggle('rf-sel',details)
      if (!details) return
      const n=selected,task=n.type==='task',out=n.type==='output', path=ordered(flow), index=path.indexOf(n)
      const title=task?'Starting task':out?'Session output':'Step settings'
      const input=(key,label,value,max) => '<label>'+label+'<input class="field" data-key="'+key+'" maxlength="'+max+'" value="'+esc(value)+'"></label>'
      let html='<div class="rf-heading">'+badge(n.type)+'<strong>'+title+'</strong><div class="spacer"></div>'+button('details','x','','Hide inspector')+'</div>'
      if (out) {
        html+='<p>The final response appears in your session. Each step receives the previous step’s findings.</p>'+
          '<h4>Run order</h4>'+path.map(a=>'<button class="rf-item" data-f="select" data-v="'+a.id+'">'+badge(a.type)+'<span class="truncate">'+
            esc(a.name)+'</span><small>'+esc(a.mode)+'</small></button>').join('')
      } else {
        html+=task?input('flowName','Flow name',flow.name,64):input('name','Role name',n.name,40)
        if (step(n)) html+='<h4>Mode</h4><div class="rf-modes">'+Object.keys(modes).map(m=>
          '<button data-f="mode" data-v="'+m+'" aria-pressed="'+(n.mode===m)+'">'+m+'</button>').join('')+'</div><p>'+modes[n.mode]+'</p>'
        html+='<label class="rf-prompt">'+(task?'What should this flow do?':'Instructions')+
          '<textarea class="field" data-key="instructions" maxlength="6000" placeholder="Describe the goal…">'+esc(n.instructions)+'</textarea></label>'
        if(step(n) && (skills.length||n.skill)) {
          const missing=n.skill&&!skills.some(s=>s.name===n.skill)
          html+='<label>Linked skill<span class="rf-select"><select class="field" data-key="skill"><option value="">None</option>'+
            (missing?'<option selected value="'+esc(n.skill)+'">/'+esc(n.skill)+' · unavailable</option>':'')+
            skills.map(s=>'<option value="'+esc(s.name)+'" '+(s.name===n.skill?'selected':'')+'>/'+esc(s.name)+' · '+esc(s.mode)+'</option>').join('')+'</select>'+pic('down')+'</span></label>'
          if(n.skill){
            try{
              const [bound]=resolveSkills({steps:[n]},expand)
              html+='<details class="rf-skill"><summary>Preview combined instructions</summary><p>'+esc(bound.instructions)+'</p></details>'
            }catch(e){html+='<p class="rf-missing">'+esc(e.message)+'</p>'}
          }
        }
        html+='<label>Connect to<span class="rf-select"><select class="field" data-key="next"><option value="">Disconnected</option>'+
          flow.nodes.filter(a=>a!==n&&a.type!=='task').map(a=>'<option value="'+a.id+'" '+(a.id===n.next?'selected':'')+'>'+
            esc(a.name||'Unnamed step')+'</option>').join('')+'</select>'+pic('down')+'</span></label>'
        if (task) html+='<p class="rf-help">Drag a node to move it. Drag between ports to connect steps, or click a line to disconnect.</p>'
        if (step(n)) {
          html+='<div class="rf-end">'+button('earlier','up','','Move step earlier')+button('later','down','','Move step later')+
            '<div class="spacer"></div>'+button('remove','trash','Delete')+'</div>'
        }
      }
      editor.innerHTML=html
      if (step(n)) {
        q('[data-f="earlier"]').disabled=index<=1 || path.length!==flow.nodes.length
        q('[data-f="later"]').disabled=index>=path.length-2 || path.length!==flow.nodes.length
        q('[data-f="remove"]').disabled=flow.nodes.length<=3
      }
    }
    function select(n,show=true) {
      selected=n
      if (show) details=true
      wire=null
      inspect(); draw(); reveal()
    }
    function switchFlow(f,focus=false) {
      const i=flows.indexOf(f)
      if (i>=0) flows.splice(i,1)
      flows.unshift(f); flow=f
      select(start(flow),focus)
      fit(); changed()
      if (focus) q('[data-key="flowName"]')?.select()
    }
    function hideMenu() { menu='';popup.hidden=true;popup.innerHTML='' }
    function showMenu(kind,anchor) {
      if (kind===menu) return hideMenu()
      wire=null; draw()
      menu=kind
      if (kind==='library') {
        popup.innerHTML='<h4>Saved flows</h4><div class="rf-list">'+flows.map(f=>button('load',f===flow?'check':'flow',f.name.trim()||'Untitled flow','Open '+(f.name||'flow'),f.id)).join('')+'</div>'+
          '<hr>'+button('new','plus','New flow')+button('gameQA','flask','Game QA template')+
          button('duplicate','copy','Duplicate flow')+button('delete','trash','Delete flow')
        for (const action of ['new','gameQA','duplicate']) q('[data-f="'+action+'"]').disabled=flows.length>=maxFlows
      } else if (kind==='delete') {
        popup.innerHTML='<h4>Delete this flow?</h4><p>'+esc(flow.name||'Untitled flow')+' will be removed from this Mac.</p>'+
          button('cancel','','Cancel')+button('confirmDelete','trash','Delete flow')
      } else {
        const prev=selected.type==='output'?flow.nodes.find(n=>n.next===selected.id)||start(flow):selected
        popup.innerHTML='<h4 class="truncate">Insert after '+esc(prev.name)+'</h4>'+
          Object.keys(roles).filter(type=>step({type})).map(type=>'<button class="rf-item" data-f="insert" data-v="'+type+'">'+badge(type)+
            '<span>'+roles[type][0]+'</span><small>'+roles[type][1]+'</small></button>').join('')
      }
      popup.hidden=false
      const r=host.getBoundingClientRect(), a=(anchor||q('[data-f="library"]')).getBoundingClientRect()
      popup.style.left=limit(a.left-r.left,8,r.width-popup.offsetWidth-8)+'px'
    }
    function link(a,b) {
      wire=null
      const err=connect(flow,a,b)
      if (err) message(err)
      else changed()
      inspect();draw()
    }
    function socketClick(n,kind) {
      if (!wire) { wire={n,kind};draw();return }
      if (n===wire.n || kind===wire.kind) { wire=null;draw();return }
      if (wire.kind==='output') link(wire.n.id,n.id)
      else link(n.id,wire.n.id)
    }
    function run() {
      let plan
      try { plan=compile(flow);resolveSkills(plan,expand) }
      catch(e) {
        const missing=flow.nodes.find(n=>!n.name.trim() || !n.instructions.trim())
        if (missing || !flow.name.trim()) select(!flow.name.trim()?start(flow):missing)
        message(e.message)
        return
      }
      teardown()
      onRun?.(plan)
    }
    listen(host,'input',e=>{
      const {key}=e.target.dataset
      if (!['flowName','name','instructions'].includes(key)) return
      if (key==='flowName') flow.name=e.target.value
      else selected[key]=e.target.value
      if(key==='instructions' && selected.skill && q('.rf-skill p')){
        q('.rf-skill p').textContent=resolveSkills({steps:[selected]},expand)[0].instructions
      }
      changed();draw()
    })
    listen(host,'change',e=>{
      if (e.target.dataset.key==='next') link(selected.id,e.target.value)
      if (e.target.dataset.key==='skill' && step(selected)){
        if(e.target.value)selected.skill=e.target.value
        else delete selected.skill
        changed();draw();inspect()
      }
    })
    listen(host,'click',e=>{
      const b=e.target.closest('[data-f]')
      if (!b) {
        if (e.detail===0 && e.target.closest('[data-node]')) {
          const n=byId(flow,e.target.closest('[data-node]').dataset.node), socket=e.target.closest('[data-port]')
          if (socket) socketClick(n,socket.dataset.port)
          else select(n)
        }
        return
      }
      const {f,v}=b.dataset
      if (f==='library'||f==='add'||f==='delete') {
        if (f==='add'&&flow.nodes.length>=maxSteps+2) return message('This flow already has 8 steps.')
        return showMenu(f,f==='delete'?null:b)
      }
      hideMenu()
      switch (f) {
        case 'close':teardown();return
        case 'run':run();return
        case 'details':details=!details;inspect();if (host.clientWidth<850) fit();return
        case 'load':switchFlow(flows.find(a=>a.id===v));return
        case 'new':switchFlow(makeFlow(false),true);return
        case 'gameQA': {
          const example=makeGameQA()
          for (let i=2;flows.some(f=>f.name===example.name);i++) example.name='Game QA '+i
          switchFlow(example,true)
          return
        }
        case 'duplicate':switchFlow({...clone(flow),id:uid(),name:flow.name.slice(0,57)+' copy'},true);return
        case 'confirmDelete':flows.shift();switchFlow(flows[0]||makeFlow(true));return
        case 'select':select(byId(flow,v));return
        case 'insert': {
          const n=insert(flow,selected.id,v)
          if (!n) return
          select(n);fit();changed()
          q('[data-key="name"]')?.select()
          return
        }
        case 'mode':selected.mode=v;break
        case 'earlier':case 'later':move(flow,selected,f==='earlier'?-1:1);fit();break
        case 'remove':selected=remove(flow,selected)||selected;break
        case 'arrange':arrange(flow);fit();break
        case 'fit':fit();return
        case 'in':zoom(view.z*1.18);return
        case 'out':zoom(view.z/1.18);return
        case 'zoom':zoom(1);return
        default:return
      }
      wire=null;changed();inspect();draw()
    })
    const point = e => {
      const r=surface.getBoundingClientRect()
      return [(e.clientX-r.left-view.x)/view.z,(e.clientY-r.top-view.y)/view.z]
    }
    listen(host,'pointerdown',e=>{
      if (!e.target.closest('.rf-menu,[data-f="library"],[data-f="add"]')) hideMenu()
      if (!surface.contains(e.target)||e.button!==0||drag) return
      e.preventDefault()
      surface.focus({preventScroll:true})
      const card=e.target.closest('[data-node]'),n=card&&byId(flow,card.dataset.node)
      const port=e.target.closest('[data-port]'),edge=e.target.closest('[data-link]')
      if (wire) {
        if (n) socketClick(n,port?.dataset.port)
        else {wire=null;draw()}
        return
      }
      if (edge) {
        link(edge.dataset.link,'')
        message('Link removed. Drag from a port to reconnect.')
        return
      }
      drag={id:e.pointerId,n,x:n?n.x:view.x,y:n?n.y:view.y,px:e.clientX,py:e.clientY,moved:false}
      if (e.isTrusted) surface.setPointerCapture(e.pointerId)
      if (port) wire={n,kind:port.dataset.port}
      else if (n) { selected=n;inspect() }
      draw()
    })
    listen(surface,'pointermove',e=>{
      if (!drag || e.pointerId!==drag.id) return
      const dx=e.clientX-drag.px,dy=e.clientY-drag.py
      if (!drag.moved && Math.hypot(dx,dy)<3) return
      drag.moved=true
      surface.classList.add('rf-grab')
      if (wire) wire.p=point(e)
      else if (drag.n) {
        drag.n.x=limit(Math.round(drag.x+dx/view.z),-5000,5000)
        drag.n.y=limit(Math.round(drag.y+dy/view.z),-5000,5000)
      } else {
        view.x=drag.x+dx;view.y=drag.y+dy;transform();return
      }
      draw()
    })
    function release(e) {
      if (!drag||drag.id!==e.pointerId) return
      const {n,moved}=drag
      drag=null
      surface.classList.remove('rf-grab')
      if (e.type==='pointercancel') { wire=null;draw();return }
      if (wire&&moved) {
        const [x,y]=point(e)
        const target=flow.nodes.find(a=>a!==n && x>=a.x-15&&x<=a.x+W+15&&y>=a.y-15&&y<=a.y+H+15)
        if (target) socketClick(target)
        else {wire=null;draw()}
      } else if (!wire && n) {
        if (moved) changed()
        else select(n)
      } else if (!n && !moved && host.clientWidth<850 && details) { details=false;inspect();fit() }
    }
    listen(surface,'pointerup',release)
    listen(surface,'pointercancel',release)
    listen(surface,'wheel',e=>{
      e.preventDefault()
      if (e.ctrlKey||e.metaKey) {
        const r=surface.getBoundingClientRect()
        zoom(view.z*Math.exp(-e.deltaY*.012),e.clientX-r.left,e.clientY-r.top)
      } else {view.x-=e.deltaX;view.y-=e.deltaY;transform()}
    },{passive:false})
    listen(host,'keydown',e=>{
      if (e.key==='Escape') {
        e.stopPropagation();e.preventDefault()
        if (menu) hideMenu()
        else if (wire) {wire=null;drag=null;draw()}
        else if (details && host.clientWidth<850) {details=false;inspect();fit()}
        else teardown()
      } else if (e.target===surface && (e.key==='Backspace'||e.key==='Delete')) {
        e.preventDefault()
        if (step(selected)) {selected=remove(flow,selected)||selected;changed();inspect();draw()}
      }
    })
    const observer=new ResizeObserver(()=>fit())
    observer.observe(surface)
    teardown=()=>{
      teardown=undefined
      events.abort();observer.disconnect();clearTimeout(noticeTimer);flush()
      host.hidden=true;host.innerHTML=''
      onClose?.()
    }
    inspect();draw();fit();host.focus({preventScroll:true})
  }
  root.ReflectFlows={open,resolveSkills,close:()=>teardown?.()}
})(globalThis)
