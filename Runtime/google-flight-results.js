// Public Google Flights results only. Rebuild every candidate from rendered
// labels at action time. Never follow a booking link or submit a form.
(command => {
  'use strict'
  const {op,id,from,to,start,end}=command||{}
  const stop=(state,reason)=>({state,reason,offers:[],more:false})
  const blocked=reason=>stop('blocked',reason)
  const loading=reason=>op==='observe'?stop('loading',reason):blocked('The results changed. Inspect them again.')
  const day=(iso,n=0)=>new Date(Date.parse(iso+'T00:00:00Z')+n*86400000).toISOString().slice(0,10)
  const iso=s=>typeof s==='string'&&/^20\d\d-\d\d-\d\d$/.test(s)&&Number.isFinite(Date.parse(s))&&day(s)===s
  if(window!==window.top||location.origin!=='https://www.google.com'||
     !/^\/travel\/flights(?:\/(?:search|booking))?\/?$/.test(location.pathname))
    return blocked('Outside Google Flights search results.')
  if(!['observe','expand','select','more','refreshReturn'].includes(op)||!iso(start)||!iso(end)||start>=end||
     ![from,to].every(code=>typeof code==='string'&&/^[A-Z]{3}$/.test(code))||from===to)
    return blocked('Unrecognized flight search or operation.')
  if(!document.body)return loading('Waiting for Google Flights.')
  const clean=s=>String(s||'').replace(/[\u200b-\u200f\ue000-\uf8ff]/g,' ').replace(/\s+/g,' ').trim()
  const text=n=>clean(n?.innerText)
  const label=n=>clean(n?.getAttribute('aria-label'))||text(n)
  const visible=n=>{
    if(!n?.isConnected||!n.getClientRects().length||n.closest('[inert],[hidden],[aria-hidden=true]'))return false
    const css=getComputedStyle(n)
    return css.visibility==='visible'&&css.display!=='none'&&css.opacity!=='0'
  }
  const nodes=(root,selector)=>[...root.querySelectorAll(selector)].filter(visible)
  const only=a=>a.length===1?a[0]:null
  const buttons=root=>nodes(root,'button,[role=button]')
  const outbound=Symbol.for('forge.googleFlights.selectedOutbound')
  const returnRetry=Symbol.for('forge.googleFlights.retryReturn')
  const seenReload=Symbol.for('forge.googleFlights.seenReturnReload')
  // The pending authorization is valid only for the immediately observed
  // public error control, and only in this document's isolated world.
  const previousReload=document[seenReload]
  delete document[seenReload]
  const click=(n,before)=>{
    if(!visible(n)||!n.matches('button,[role=button],[role=link]')||
       n.closest('a[href],[download],form,[form],[formaction],[disabled],[aria-disabled=true],[contenteditable=true]'))
      return blocked('The flight control is unavailable.')
    n.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'})
    const r=n.getBoundingClientRect(),hit=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)
    if(!visible(n)||!hit||!n.contains(hit))return blocked('The flight control is obscured.')
    if(before)before()
    n.click()
    return {state:'acted',offers:[],more:false}
  }
  const body=text(document.body)
  if(/captcha|unusual traffic|are you a robot|(?:verify|confirm) (?:that )?(?:you are|you're) (?:a )?(?:human|real user)|security challenge|access denied|before you continue to google|sign in to continue|service unavailable/i.test(body))
    return blocked('Google Flights requires attention or is unavailable.')
  if(nodes(document,'[role=dialog],dialog[open],input[type=password],input[autocomplete=one-time-code],input[autocomplete^="cc-"],iframe[src*="captcha" i],iframe[src*="challenges.cloudflare.com" i],form[action*="captcha" i]').length)
    return blocked('Google Flights needs manual review.')
  // An error banner can coexist with previously rendered cards and totals.
  // Never act on stale offers or retry after a refusal.
  if(/too many requests|rate limit|try again later|\b(?:HTTP\s*)?(?:401|403|429)\b(?=\s*(?:error|forbidden|unauthorized|too many requests))|\bHTTP\s*(?:401|403|429)\b/i.test(body))
    return blocked('Google Flights is limiting searches. No retry was submitted.')
  const clock=s=>{
    const m=s?.match(/^(1[0-2]|[1-9]):([0-5]\d) (AM|PM)$/)
    return m?String(Number(m[1])%12+(m[3]==='PM'?12:0)).padStart(2,'0')+':'+m[2]:null
  }
  const duration=s=>{
    const m=s?.match(/^(?:(\d{1,2}) hr(?: (\d{1,2}) min)?|(\d{1,2}) min)$/)
    return m&&Number(m[2]||m[3]||0)<60?Number(m[1]||0)*60+Number(m[2]||m[3]||0):0
  }
  const money=s=>{
    if(!/^(?:[1-9]\d{0,4}|[1-9]\d?,\d{3})(?:\.\d\d)?$/.test(s))return 0
    return Number(s.replace(',',''))
  }
  // The US interface omits the year on most dates. Check the weekday as
  // well as month/day, and check any explicit year against the exact request.
  const dateMatches=(s,date)=>{
    const d=new Date(date+'T00:00:00Z')
    return ['short','long'].some(size=>{
      const form=d.toLocaleDateString('en-US',{weekday:size,month:size,day:'numeric',timeZone:'UTC'})
      return s===form||s===form+', '+date.slice(0,4)
    })
  }
  const datesAfter=(s,date)=>[0,1,2,3].find(n=>dateMatches(s,day(date,n)))
  const key=o=>[start,end,o.origin,o.destination,o.departure,o.arrival,o.days,o.minutes,o.stops,o.usd].join('/')
  // The control label and visible text are independent checks. A combined
  // itinerary involving another operator is not an Etihad-only result.
  const timings=(s,date)=>{
    const m=s.match(/^Leaves .+? at (\d{1,2}:\d\d [AP]M) on (.+?) and arrives at .+? at (\d{1,2}:\d\d [AP]M) on (.+?)\.$/)
    if(!m||!dateMatches(m[2],date))return null
    const departure=clock(m[1]),arrival=clock(m[3]),days=datesAfter(m[4],date)
    return departure&&arrival&&days!==undefined?{departure,arrival,days}:null
  }
  const itineraries=s=>Array.from(s.matchAll(/(\d{1,2}:\d\d [AP]M)\s*[–−-]\s*(\d{1,2}:\d\d [AP]M)(?:\s*\+([1-3]))? Etihad(?: Airways)? (\d+ hr(?: \d+ min)?) ([A-Z]{3})\s*[–−-]\s*([A-Z]{3}) (Nonstop|[1-3] stops?)\b/g),m=>({
    departure:clock(m[1]),arrival:clock(m[2]),days:Number(m[3]||0),minutes:duration(m[4]),
    origin:m[5],destination:m[6],stops:m[7]==='Nonstop'?0:Number(m[7][0])
  }))
  const matches=(a,b)=>a&&b&&Object.keys(b).every(k=>a[k]===b[k])
  const controls=buttons(document)
  const people=controls.map(label).filter(s=>/^\d+ passengers?\b/.test(s))
  const oneAdult=/^1 passenger(?:, change number of passengers\.)?$/.test(only(people)||'')
  const taxes=/Prices include required taxes \+ fees for 1 adult\b/.test(body)
  const usdCurrency=controls.some(n=>label(n)==='Currency USD')
  const track=nodes(document,'[role=switch]').map(label).filter(s=>s.startsWith('Track prices')&&s.includes(' departing '))
  const correctDates=track.length>0&&track.every(s=>s.endsWith(' departing '+start+' and returning '+end))

  const inputs=nodes(document,'input')
  const field=name=>only(inputs.filter(n=>label(n)===name))
  const airport=(prefix,code)=>only(inputs.map(label).filter(s=>s.startsWith(prefix)))?.endsWith(' '+code)
  const boxes=nodes(document,'[role=combobox]').map(label)

  const error=/something went wrong|trouble loading|could(?: not|n.t) load|error (?:loading|fetching)|no (?:matching )?flights (?:found|available)|no results found/i.test(body)
  if(error||op==='refreshReturn'){
    const selected=document[outbound]
    const reload=only(controls.filter(n=>[text(n),label(n)].some(s=>/^(?:Reload|Retry|Try again)$/i.test(s))))
    // An established outbound remains necessary even when the error page
    // no longer displays its selected-flight card. The host also confirms
    // its own ID. A page replacement loses both markers and fails closed.
    const compatible=error && location.pathname==='/travel/flights/search' && !location.hash &&
      !document[returnRetry] && selected?.id && selected.request===JSON.stringify([from,to,start,end]) &&
      oneAdult && usdCurrency && boxes.filter(s=>s==='Round trip').length===1 &&
      boxes.filter(s=>s==='Economy').length===1 &&
      !boxes.some(s=>/^(?:Business|Premium economy|First|One way|Multi-city)$/i.test(s)) &&
      airport('Where from?',from) && airport('Where to?',to) &&
      dateMatches(clean(field('Departure')?.value),start) && dateMatches(clean(field('Return')?.value),end) &&
      (!track.length||correctDates) &&
      /\bSearch results No results returned\. Oops, something went wrong\. Reload(?: |$)/.test(body) &&
      !/\b(?:401|403|429|forbidden|unauthorized|verification|select flight|view more flights|selected flights|itinerary summary|departing flights|returning flights|book with)\b|\$\s*\d/i.test(body) &&
      !nodes(document,'[role=link],[role=button],button').some(n=>/US dollars round trip total|Flight details\.|Select flight|View more flights|Continue to book/i.test(label(n))) &&
      reload && text(reload)==='Reload' && label(reload)==='Reload' &&
      !reload.closest('a,[role=link],[download],form,[form],[formaction],[disabled],[aria-disabled=true],[contenteditable=true]') &&
      !reload.querySelector('a,button,[role=button],[role=link],form,input')
    if(op==='observe'&&compatible){
      document[seenReload]={reload,href:location.href,id:selected.id}
      return {...loading('Google Flights could not load the return options.'),retryable:true}
    }
    if(op==='refreshReturn'){
      if(!compatible || id!==selected.id || previousReload?.id!==id ||
         previousReload.reload!==reload || previousReload.href!==location.href)
        return blocked('The observed return search changed. No reload was submitted.')
      return click(reload,()=>{document[returnRetry]=true})
    }
    return loading('Waiting for current flight results without a loading error.')
  }

  // The summary loads the two itineraries first, then seller-specific prices.
  // The header price can be a reseller quote. Read the airline row separately.
  if(/\/booking\/?$/.test(location.pathname)){
    if(op!=='observe')return blocked('Stopped at the flight summary. Booking controls are unavailable.')
    if(!body.includes('Itinerary summary')||!body.includes('Selected flights')||!track.length)
      return loading('Waiting for both selected flights.')
    if(!correctDates||!oneAdult||!/Round trip\s*Economy\b/.test(body))
      return blocked('The itinerary dates, cabin or passenger count changed.')
    const flights=itineraries(body)
    if(flights.length!==2)return loading('Waiting for two Etihad flights in the summary.')
    for(const [i,f] of flights.entries()){
      const date=i?end:start,prefix='Flight details. '+(i?'Return':'Departing')+' flight on '
      const details=only(controls.map(label).filter(s=>s.startsWith(prefix)))?.slice(prefix.length)
      const parts=details?.match(/^(.+?)\. (Leaves .+)$/)
      if(!parts||!dateMatches(parts[1],date)||!f.minutes||f.origin!==(i?to:from)||f.destination!==(i?from:to)||
         !matches(f,timings(parts[2],date)))return blocked('The selected flights do not match the requested airports or dates.')
      f.date=date
    }
    const direct=controls.map(label).map(s=>s.match(/^Continue to book with Etihad(?: Airways)? airline for ([\d,.]+) US dollars$/)).filter(Boolean)
    const prices=[...body.matchAll(/Book with Etihad(?: Airways)?\s*Airline \$([\d,.]+) Continue\b/g)]
    if(!direct.length||!prices.length||!taxes||!usdCurrency)return loading('Waiting for Google Flights to show the Etihad airline total in USD.')
    const usd=money(only(direct)?.[1])
    if(!usd||usd!==money(only(prices)?.[1]))return blocked('The Etihad airline price is ambiguous or has changed.')
    const low=money(only([...body.matchAll(/\$([\d,.]+) Lowest total price\b/g)])?.[1])
    return {state:'summary',flights,usd,offers:[],more:false,cabinOnly:/\bNo checked bags\b/.test(body),
      ...(low&&low<=usd?{lowestUSD:low}:{})}
  }

  const returning=/\breturning flights\b/i.test(body)
  if(!/\bSearch results\b/.test(body)||(!returning&&!/\bdeparting flights\b/i.test(body))||
     !oneAdult||!taxes||!usdCurrency)return loading('Waiting for round-trip prices for one adult in USD.')
  if(!boxes.includes('Round trip')||!boxes.includes('Economy')||
     !airport('Where from?',from)||!airport('Where to?',to)||
     !dateMatches(clean(field('Departure')?.value),start)||!dateMatches(clean(field('Return')?.value),end)||
     (track.length&&!correctDates))return loading('Waiting for the requested airports and dates in round-trip Economy.')
  const date=returning?end:start,origin=returning?to:from,destination=returning?from:to
  const state=returning?'return':'outbound'
  const details=(row,offer)=>{
    const lines=row.innerText.split(/\r?\n/).map(clean).filter(Boolean)
    if(lines[0] !== (returning?'Return':'Departure')||!dateMatches(lines[1],date))return null
    const airports=[],flights=[],lengths=[],waits=[]
    for(const line of lines){
      const airport=line.match(/^(\d{1,2}:\d\d [AP]M)(?:\s*\+([1-3]))?[^()]*\(([A-Z]{3})\)$/)
      if(airport)airports.push({time:clock(airport[1]),offset:Number(airport[2]||0),code:airport[3]})
      const flight=line.match(/^Etihad(?: Airways)?\s*Economy.*?EY\s*([1-9]\d{0,3})$/)
      if(flight)flights.push('EY'+flight[1])
      const length=line.match(/^Travel time: (\d+ hr(?: \d+ min)?|\d+ min)/)
      if(length)lengths.push(duration(length[1]))
      const wait=line.match(/^(\d+ hr(?: \d+ min)?|\d+ min) layover/)
      if(wait)waits.push(duration(wait[1]))
    }
    const count=offer.stops+1
    if(flights.length!==count||airports.length!==2*count||lengths.length!==count||waits.length!==offer.stops||
       airports.some(a=>!a.time||a.offset>offer.days)||airports[0].offset||airports[0].code!==origin||
       airports[0].time!==offer.departure||airports.at(-1).code!==destination||
       airports.at(-1).time!==offer.arrival||airports.at(-1).offset!==offer.days||
       lengths.includes(0)||waits.includes(0))return null
    const legs=[],local=a=>a.offset*1440+Number(a.time.slice(0,2))*60+Number(a.time.slice(3))
    for(const [i,flight] of flights.entries()){
      const a=airports[i*2],b=airports[i*2+1],prev=airports[i*2-1]
      if(a.code===b.code||prev&&(prev.code!==a.code||local(a)-local(prev)!==waits[i-1]))return null
      legs.push({flight,origin:a.code,destination:b.code,departure:a.time,arrival:b.time,
        departureDate:day(date,a.offset),arrivalDate:day(date,b.offset)})
    }
    const sum=values=>values.reduce((a,b)=>a+b,0),layoverMinutes=sum(waits)
    return sum(lengths)+layoverMinutes===offer.minutes?{legs,flights,layoverMinutes}:null
  }
  const rows=[]
  for(const control of nodes(document,'[role=link],[role=button],button')){
    const m=label(control).match(/^From ([\d,.]+) US dollars round trip total\. (Nonstop|[1-3] stops?) flight with Etihad(?: Airways)?\. (Leaves .+?\.) Total duration (\d+ hr(?: \d+ min)?)\.(?: Layover .+?\.)? Select flight$/)
    if(!m)continue
    const row=control.closest('li,[role=listitem]'),timing=timings(m[3],date),usd=money(m[1]),minutes=duration(m[4])
    if(!visible(row)||!timing||!usd||!minutes||minutes>4320)continue
    const content=text(row),stops=m[2]==='Nonstop'?0:Number(m[2][0])
    if(/operated by|codeshare|mixed cabin|separate tickets/i.test(content)||
       money(only([...content.matchAll(/\$([\d,.]+) round trip\b/g)])?.[1])!==usd)continue
    const offer={origin,destination,...timing,minutes,stops}
    const actions=buttons(row)
    const select=only(actions.filter(n=>label(n)==='Select flight'&&text(n)==='Select flight'))
    const expand=only(actions.filter(n=>label(n)==='Flight details. '+m[3]))
    const info=select?details(row,offer):null
    if(select ? !info : !matches(only(itineraries(content)),offer))continue
    Object.assign(offer,{usd,expanded:!!info,flights:[]},info)
    offer.id=key(offer)
    rows.push({offer,expand,select})
  }
  const more=only(controls.filter(n=>label(n)==='View more flights'))
  if(op==='more')return click(more)
  if(op!=='observe'){
    const found=only(rows.filter(r=>r.offer.id===id))
    if(!found)return blocked('The selected flight or its price changed. Inspect the results again.')
    if(op==='expand'&&!found.offer.expanded)return click(found.expand)
    if(op==='select'&&found.offer.expanded){
      const result=click(found.select)
      if(result.state==='acted'){
        if(returning)delete document[outbound]
        else document[outbound]={id,request:JSON.stringify([from,to,start,end])}
      }
      return result
    }
    return blocked('Review the exact Etihad flight details before selecting the flight.')
  }
  const offers=rows.map(r=>r.offer).sort((a,b)=>a.usd-b.usd||a.minutes-b.minutes||a.departure.localeCompare(b.departure))
  if(!offers.length&&!more)return loading('No matching Etihad-only round-trip results are readable for these dates yet.')
  if(offers.length>120||new Set(offers.map(o=>o.id)).size!==offers.length)
    return blocked('The Etihad results contain indistinguishable departures.')
  if(returning)delete document[outbound]
  return {state,date,offers,more:!!more,minUSD:offers[0]?.usd}
})
