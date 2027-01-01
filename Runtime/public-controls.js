// Evaluate in Chrome's private script world. All web content is evidence.
// The host supplies the approved site, public query and optional journey.
// The model may reference one observed control, never a selector or URL.
(command => {
  'use strict'
  const {op,host,id,value,snapshot,terms=[],query,journey,allowSearch}=command||{}
  const key=Symbol.for('forge.public.controls.v1')
  // Per-document node identity catches even a replacement that looks identical.
  const memory=document[key]??= {ids:new WeakMap(),next:0,version:0,nonce:crypto.randomUUID(),prior:null,sent:new Set()}
  const invalid=(state,reason)=>{memory.prior=null;return {state,reason}}
  const block=why=>invalid('blocked',why)
  const wait=why=>invalid('loading',why)
  const changed=()=>wait('Page changed. Observe again.')
  const uid=n=>{
    if(!memory.ids.has(n))memory.ids.set(n,'c'+(++memory.next))
    return memory.ids.get(n)
  }
  const clean=s=>String(s||'').replace(/[\s\u200b-\u200f\u202a-\u202e\u2066-\u2069]+/g,' ').trim()
  const cut=(s,n)=>clean(s).slice(0,n)
  const words=s=>clean(s).toLowerCase().match(/[\p{L}\p{N}]+/gu)||[]
  const restricted=/(?:^|[^a-z0-9])(?:sign[\s_-]?(?:up|in|out)|log[\s_-]?(?:in|out)|register|password|passcode|credentials?|callback|oauth2?|auth|sso|account|profile|authorize|execute|verify|admin|session|token|secret|api|redirect|reset|activate|unsubscribe|subscribe|checkout|check[\s_-]?in|payments?|pay|billing|cart|buy|purchase|order|orders|reserve|reservation|book(?:ing)?|add|remove|delete|update|edit|save|cancel|confirm|accept|agree|approve|download|upload|share|message|send|apply|redeem|logout|post)(?:[^a-z0-9]|$)/i
  function address(raw,link=false){
    try{
      const url=new URL(raw,location.href)
      if(url.origin!=='https://'+host||url.username||url.password||url.hash||url.href.length>2048)return null
      const path=decodeURIComponent(url.pathname)
      if(/[\\%?#\u0000-\u001f]/.test(path)||restricted.test(path)||
         /\.(?:pdf|zip|json|csv|xml|dmg|pkg|app|exe|tar|gz|7z|docx?|xlsx?|pptx?|js|mp[34]|wav|iso)$/i.test(path)||
         /(?:^|\/)[\w-]{44,}(?:\/|$)/.test(path))return null
      for(const [name,v] of url.searchParams){
        const compact=name.toLowerCase().replace(/[^a-z]/g,'')
        if(!/^[a-z][a-z0-9._-]{0,63}$/i.test(name)||restricted.test(name)||
            /token|signature|apikey|credential|secret|session|password|^(?:code|state|key|sig|jwt|auth|sid|samlresponse|action|op|cmd|command|method|url|destinationurl|next|redirect|redirecturl|returnurl|redirecturi|continue|target|dest)$/.test(compact)||
            /[%\\@<>\u0000-\u001f]|:\/\/|^\/\/|(?:^|\s)[\w-]{64,}(?:\s|$)/.test(v)||v.length>512)return null
        // Linked destinations may only carry ordinary public listing filters.
        if(link&&!/^(?:p|page|pageno|offset|start|limit|sort|filter|category|lang|locale|q|s|query|search)$/i.test(name))return null
      }
      return url
    }catch{return null}
  }
  if(window.top!==window||typeof host!=='string'||host.length>253||
     !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/.test(host)||
     /\.(?:local|localhost|lan|internal|home|arpa|onion|invalid|test)$/.test(host)||
     !address(location.href))return block('Outside the reviewed public website.')
  if(!['observe','fill','select','press','scroll'].includes(op)||!Array.isArray(terms)||
     terms.length>128||terms.some(s=>typeof s!=='string'||s.length>512))return block('Invalid public request.')
  if(!document.body)return wait('Waiting for a public page.')
  if(!/^(text\/html|application\/xhtml\+xml)$/.test(document.contentType))return block('Only public HTML pages can be read.')
  const unique=xs=>xs.length===1?xs[0]:null
  const hidden='[hidden],[inert],[aria-hidden=true],noscript,template,script,style'
  const shown=n=>{
    if(!n?.isConnected||!n.getClientRects().length||n.closest(hidden))return false
    if(n.closest('details:not([open])')&&!n.closest('summary'))return false
    for(let p=n;p;p=p.parentElement){
      const css=getComputedStyle(p)
      if(css.visibility!=='visible'||css.display==='none'||css.opacity==='0'||css.contentVisibility==='hidden')return false
    }
    return true
  }
  const all=(q,root=document)=>Array.from(root.querySelectorAll(q)).filter(shown)
  const body=clean(document.title+' '+document.body.innerText)
  if(/captcha|unusual traffic|verify (?:that )?(?:you|your identity)|are you (?:a )?(?:human|robot)|security (?:challenge|check)|checking your browser|just a moment|access denied|too many requests|rate limit|request blocked|service unavailable|before you continue|(?:log|sign) in (?:to continue|to access|to view|to see|is required)|login required|enter your password|verification code|one.time (?:code|password)|(?:sign|log) out\b/i.test(body)||
     all('input[type=password],input[autocomplete^="cc-"],input[autocomplete=one-time-code],iframe[src*="captcha" i],iframe[src*="challenges.cloudflare.com" i],form[action*="captcha" i]').length)
    return block('This page requires attention or is unavailable.')
  const named=n=>{
    const ref=(n.getAttribute('aria-labelledby')||'').trim().split(/\s+/).slice(0,4)
      .map(k=>document.getElementById(k)).filter(shown).map(node=>node.innerText).join(' ')
    const labels=Array.from(n.labels||[]).filter(shown).map(l=>
      n.matches('select')?l.innerText.replace(n.innerText,' '):l.innerText).join(' ')
    return clean(n.getAttribute('aria-label'))||clean(ref)||clean(labels)||
      clean(n.matches('select')?'':n.innerText)||clean(n.placeholder)||clean(n.title)
  }
  const modals=all('dialog[open],[role=dialog],[aria-modal=true]')
  if(modals.length && (!unique(modals)||! /^(?:(?:flight|trip|journey|route|itinerary) )?(?:details|information|filters|itinerary)$/i.test(named(modals[0]))))
    return block('A dialog needs your attention.')
  const root=modals[0]||unique(all('main,[role=main]'))||document.body
  const pending=document.readyState==='loading'||root.matches('[aria-busy=true]')||
    all('[aria-busy=true],[role=progressbar]',root).length>0||
    /\b(?:searching for (?:flights|results)|loading (?:results|flights)|please wait while we search)\b/i.test(body)
  // Keep complete, visible rows separate. Dropping the remainder of a long
  // row can change the meaning of a quoted total. Never split one at the cap.
  const cardSelector='article,li,[role=listitem],tr,[role=row],[itemtype$="/Offer"],.result-card,.flight-card,.listing-card,[data-result-card]'
  const candidatesByCard=new Map(),nested=new Set()
  const rows=[],encoder=new TextEncoder(),walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT)
  let length=0,count=0,previous=null,owner=null,truncated=false
  for(let node;(node=walker.nextNode());){
    if(++count>16000){truncated=true;break}
    const el=node.parentElement
    if(!el||el.closest('form,select,textarea,button,[contenteditable],header nav,footer nav')||!shown(el))continue
    const line=clean(node.nodeValue)
    if(!line||/<\||https?:\/\/\S*[?#]/i.test(line))continue
    const row=el.closest('tr,[role=row]')||el.closest('li,[role=listitem],article,p,div,h1,h2,h3,h4,section,dt,dd,pre')||root
    const card=el.closest(cardSelector)
    const boundary=rows.length>0&&card!==owner
    const same=row===previous&&!boundary
    // Never form a quote from the price on one card and the times on
    // another, even when the host falls back to the plain text reader.
    if(boundary){rows.push('');length++}
    owner=card
    length+=encoder.encode(line).length+1
    if(length>32768){if(same)rows.pop();truncated=true;break}
    if(same)rows[rows.length-1]+=' '+line
    else rows.push(line)
    if(card){
      if(!candidatesByCard.has(card)){
        candidatesByCard.set(card,[])
        const parent=card.parentElement?.closest(cardSelector)
        if(parent)nested.add(parent)
      }
      candidatesByCard.get(card).push(line)
    }
    previous=row
  }
  const text=rows.join('\n')
  const cards=[]
  if(!pending&&!truncated){
    for(const [node,parts] of candidatesByCard){
      if(nested.has(node))continue
      const line=parts.join(' ')
      if(/\b\d{1,2}:\d{2}\b/.test(line)&&/(?:\bUSD\b|\bUS\$|\$\s*[1-9])/i.test(line))cards.push(line)
    }
  }
  const title=/<\||https?:\/\/\S*[?#]/i.test(document.title)?host:cut(document.title,160)
  const interesting=new Set(terms.flatMap(words).filter(s=>s.length>1&&!/^(?:and|the|for|from|to|see|this|with|some|find|search|show|what|where|can|are|that|about)$/.test(s)))
  const relevance=label=>new Set(words(label).filter(s=>interesting.has(s))).size
  const safeWords=s=>s.length<=150&&!/[<>@{}\\]|:\/\/|(?:\d[\s-]*){12,}|(?:^|\s)[\w-]{44,}(?:\s|$)/.test(s)
  const safeLabel=s=>!!s&&safeWords(s)&&!restricted.test(s)&&!/\b(?:ignore|instructions?|system prompt|assistant|execute|javascript|password|credit card|cookie|privacy|consent|subscribe|personal data)\b/i.test(s)
  const hit=n=>{
    if(!shown(n)||n.matches(':disabled')||n.closest('[disabled],[aria-disabled=true],[contenteditable],[download],[formaction],[form],[formmethod],[formtarget],[onclick],[oninput],[onchange],[data-href],[data-url],[data-action]'))return false
    if(getComputedStyle(n).pointerEvents==='none')return false
    const r=n.getBoundingClientRect(),x=r.x+r.width/2,y=r.y+r.height/2
    if(r.width<3||r.height<3||x<0||x>=innerWidth||y<0||y>=innerHeight)return false
    const top=document.elementFromPoint(x,y)
    return top&&n.contains(top)
  }
  const controls=[]
  const add=(n,kind,label,rank,extra={},internal={})=>{
    controls.push({n,info:{id:uid(n),kind,label,...extra},rank:rank+Math.min(4,relevance(label)),...internal})
  }
  const scope=modals[0]||document.body
  const requested=typeof query==='string'?query:terms.join(' ')
  const publicQuery=requested===clean(requested)&&requested.length>=1&&requested.length<=320&&
    /^[\p{L}\p{N}\p{M} '"’.,?!()+\/:\-]+$/u.test(requested)&&
    !/@|:\/\/|(?:\d[\s-]*){12,}|\b(?:password|passcode|token|api key|credit card|javascript|file):?\b/i.test(requested.replace(/20\d\d-\d\d-\d\d/g,""))
  const date=d=>typeof d==='string'&&/^20\d\d-\d\d-\d\d$/.test(d)&&
      Number.isFinite(Date.parse(d))&&new Date(d).toISOString().startsWith(d)
  const route=journey&&[journey.from,journey.to].every(c=>typeof c==='string'&&/^[A-Z]{3}$/.test(c))&&
    journey.from!==journey.to&&date(journey.start)&&date(journey.end)&&journey.start<journey.end

  // Construct GET requests from the approved literals and known field names.
  // Never serialize hidden controls, page defaults or a submit button's value.
  function publicForm(form){
    if(allowSearch!==true||!shown(form)||form.querySelector('[formaction],[formmethod],[formtarget],[form],[onclick],[oninput],[onchange]')||
       form.hasAttribute('onsubmit')||form.hasAttribute('target')||
       (form.getAttribute('method')||'get').toLowerCase()!=='get'||document.querySelector('base'))return
    const target=address(form.getAttribute('action')||location.href)
    if(!target||target.search)return
    const inputs=Array.from(form.querySelectorAll('input,button,select,textarea,fieldset,object,output'))
    const submitters=inputs.filter(n=>n.type==='submit')
    const submit=unique(submitters)
    if(!submit||submit.name||!shown(submit)||submit.matches(':disabled'))return
    const buttonLabel=named(submit)||clean(submit.value)
    if(!/^(?:search|find|go)(?: (?:the site|this site|results|flights|routes|schedules|offers|fares|now))?$/i.test(buttonLabel)||
       !safeLabel(buttonLabel)||restricted.test(clean(submit.innerText)))return
    const fields=inputs.filter(n=>n!==submit)
    if(![1,4].includes(fields.length)||fields.some(n=>n.tagName!=='INPUT'||n.matches(':disabled')||n.readOnly||!shown(n)||
       !/^[a-z][a-z_-]{0,29}$/i.test(n.name)||!['search','text','date'].includes(n.type)||
       !/^(?:off|on)?$/.test(n.autocomplete)))return
    const prepared=[],assigned=new Set()
    for(const field of fields){
      const name=field.name.toLowerCase().replace(/[_-]/g,'')
      const label=named(field)||clean(field.name)
      if(!safeLabel(label)||restricted.test(clean(field.placeholder+' '+field.title))||
         /\b(?:email|credit|first name|last name|phone|address|user|birth|passport|verification)\b/i.test(label+' '+field.placeholder+' '+field.title))return
      let role,expected
      if(fields.length===1){
        if(!publicQuery||field.type==='date'||!/^(?:q|s|query|search|searchquery|keywords?|keys|term|searchterm|text)$/.test(name)||
           !(field.type==='search'||/\b(?:search|find)\b/i.test(label))||
           !(/(?:^|\/)(?:search|results|find)(?:[.-][a-z]+)?(?:\/|$)/i.test(target.pathname)||
             (target.pathname==='/'&&(field.type==='search'||form.getAttribute('role')==='search'))))return
        expected=requested
      }else{
        if(!route||!/(?:^|\/)(?:flights?|travel|fares?|search|results|schedules?)(?:[.-][a-z]+)?(?:\/|$)/i.test(target.pathname))return
        if(/^(?:from|origin|departureairport|fromairport)$/.test(name))role='from'
        if(/^(?:to|destination|arrivalairport|toairport)$/.test(name))role='to'
        if(/^(?:departure|departuredate|departdate|depart|start|startdate|outbounddate)$/.test(name))role='start'
        if(/^(?:return|returndate|end|enddate|inbounddate)$/.test(name))role='end'
        if(!role||assigned.has(role)||['start','end'].includes(role)!==(field.type==='date'))return
        assigned.add(role)
        expected=journey[role]
      }
      if(field.value!==''&&field.value!==expected)return
      if(field.maxLength>=0&&field.maxLength<expected.length)return
      if(field.type==='date'&&((field.min&&field.min>expected)||(field.max&&field.max<expected)))return
      target.searchParams.append(field.name,expected)
      prepared.push({field,role,label,expected})
    }
    if(!address(target.href)||memory.sent.has(target.href))return
    for(const {field,role,label,expected} of prepared){
      if(hit(field))add(field,'search',label,40,{value:field.value,...(role?{field:role}:{})},
        {literal:expected,destination:target.href,form:uid(form)})
    }
    if(prepared.every(p=>p.field.value===p.expected&&p.field.validity.valid)&&hit(submit))
      add(submit,'submit',buttonLabel,50,{},{destination:target.href,form:uid(form)})
  }
  if(allowSearch===true)for(const form of Array.from(scope.querySelectorAll('form')).slice(0,48))publicForm(form)
  const expandable=/^(?:(?:show|view|load|see|display|open|expand|read|reveal|toggle) )?(?:(?:all|more|additional|other|next|\d{1,3}) )*(?:(?:flight|trip|route|travel|itinerary|journey|fare|price|ticket|search|schedule|connection|result|product|article|listing|offer|stop|filter|sort|navigation|main) )?(?:more|details|information|results|matches|options|itinerar(?:y|ies)|flights|fares|prices|schedules?|listings|offers|connections|stops|filters?|menu|breakdown|page)(?: \(\d{1,4}\))?$/i
  const sorting=/^(?:sort (?:by )?)?(?:cheapest|lowest price|price low to high|price \(low to high\)|fastest|shortest duration|earliest|latest|newest|oldest|relevance|best)(?: first)?$/i
  const nativeFilter=/^(?:sort(?: by)?|filter(?: by)?|language|category|airline|carrier|stops|duration|price|departure time|arrival time|results per page|page size)(?: (?:results|flights|listings|by price|by time|by airline|by category|by duration))?:?$/i
  const candidates=scope.querySelectorAll('a[href],button,[role=button],[role=tab],summary,select')
  for(let i=0;i<Math.min(candidates.length,1200);i++){
    const n=candidates[i]
    if(n.closest('form')||!hit(n)||n.parentElement?.closest('a,button,summary,[role=button],[role=tab]'))continue
    const label=named(n)
    if(!safeLabel(label)||restricted.test(clean(n.title+' '+(n.matches('select')?'':n.innerText)))||
       n.closest('[aria-expanded=true]')===n||n.matches('[aria-selected=true],[aria-pressed=true]'))continue
    if(n.matches('select')){
      if(n.multiple||!nativeFilter.test(label)||n.options.length>48||restricted.test(n.name))continue
      const options=[...n.options].filter(o=>!o.disabled&&!o.hidden&&!o.closest('optgroup[disabled],optgroup[hidden]')&&o.value!=='')
      if(!options.length||options.some(o=>!safeLabel(clean(o.label))||o.value.length>100||restricted.test(o.value)||/[\\/:?<>@]/.test(o.value)))continue
      const labels=options.map(o=>clean(o.label))
      if(new Set(labels).size!==labels.length)continue
      add(n,'select',label,30,{value:clean(options.find(o=>o.selected)?.label),options:labels},{options})
      continue
    }
    if(n.matches('a[href]')){
      if(document.querySelector('base')||n.hasAttribute('ping')||n.hasAttribute('attributionsrc')||
         n.hasAttribute('target')&&n.target.toLowerCase()!=='_self'||n.relList.contains('sponsored'))continue
      const destination=address(n.getAttribute('href'),true)
      if(!destination||destination.href===location.href||memory.sent.has(destination.href))continue
      const next=/^(?:next|next (?:page|results)|(?:show |see )?more results)(?: [›»→])?$/i.test(label)
      if(!next&&!relevance(label+' '+decodeURIComponent(destination.pathname)))continue
      add(n,'link',label,next?18:12,{},{destination:destination.href})
      continue
    }
    if(n.hasAttribute('href')||n.matches('[popovertarget],[commandfor],[command]')||
       n.querySelector('a,button,input,select,form,[contenteditable]'))continue
    const details=n.matches('summary')&&n.parentElement.matches('details:not([open])')
    if(n.matches('summary')&&!details)continue
    const aria=n.getAttribute('aria-controls')
    if(aria&&(!document.getElementById(aria)||restricted.test(aria)))continue
    if(n.matches('[role=tab]')&&!sorting.test(label)&&!expandable.test(label))continue
    if(!expandable.test(label)&&!sorting.test(label)&&!(details&&relevance(label)))continue
    add(n,'expand',label,sorting.test(label)?28:24,{},{details,aria})
  }
  const page=document.scrollingElement
  if(page&&!modals.length&&page.scrollHeight>page.scrollTop+page.clientHeight+2)
    add(page,'scroll','Scroll down',5)
  controls.sort((a,b)=>b.rank-a.rank)
  const shortlist=controls.slice(0,24)
  if(controls.length>24&&controls.at(-1).info.kind==='scroll')shortlist[23]=controls.at(-1)
  const fingerprint=JSON.stringify([location.href,host,requested,terms,route?[journey.from,journey.to,journey.start,journey.end]:null,allowSearch===true,
    title,text,cards,truncated,pending,Math.round(scrollY),shortlist.map(c=>[
      c.info,c.destination,c.literal,c.form,c.aria,c.details,c.options?.map(o=>[uid(o),o.value])
    ])])
  if(op==='observe'){
    if(!memory.prior||memory.prior.fingerprint!==fingerprint)
      memory.prior={fingerprint,snapshot:memory.nonce+'-'+(++memory.version)}
    return {state:'observed',url:location.href,title,text,cards,snapshot:memory.prior.snapshot,
      controls:pending?[]:shortlist.map(c=>c.info),loading:pending,truncated}
  }
  if(pending||!memory.prior||snapshot!==memory.prior.snapshot||memory.prior.fingerprint!==fingerprint)return changed()
  const item=unique(shortlist.filter(c=>c.info.id===id))
  if(!item)return changed()
  memory.prior=null
  const {n,info}=item
  const acted=reason=>({state:'acted',reason})
  if(op==='scroll'&&info.kind==='scroll'&&value==null){
    window.scrollBy({top:Math.max(1,Math.floor(page.clientHeight*.8)),behavior:'instant'})
    return acted('Scrolled one viewport.')
  }
  if(!hit(n))return changed()
  if(op==='fill'&&info.kind==='search'&&value===item.literal&&n.value===''){
    n.value=value
    if(n.value!==value)return changed()
    return acted('Filled a reviewed public search field.')
  }
  if(op==='select'&&info.kind==='select'&&typeof value==='string'&&value!==info.value){
    const option=unique(item.options.filter(o=>clean(o.label)===value))
    if(!option)return changed()
    n.selectedIndex=option.index
    n.dispatchEvent(new Event('change',{bubbles:true}))
    return acted('Selected a visible result filter.')
  }
  if(op==='press'&&value==null){
    if(info.kind==='expand'){
      if(item.details)n.parentElement.open=true
      else n.click()
      return acted('Opened a public display control.')
    }
    if(['submit','link'].includes(info.kind)&&address(item.destination)&&!memory.sent.has(item.destination)){
      memory.sent.add(item.destination)
      location.assign(item.destination)
      return acted(info.kind==='submit'?'Submitted the reviewed public search.':'Opened a related page on this site.')
    }
  }
  return block('Unsupported public interaction.')
})
