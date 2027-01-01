// Etihad price comparison only. The host supplies a closed action vocabulary.
// Return typed facts from the rendered UI, never markup, input values or guest data.
(command => {
  'use strict'
  const blocked = reason => ({state:'blocked',reason})
  if (window.top !== window || location.origin !== 'https://digital.etihad.com' ||
      !/^\/book\//.test(location.pathname)) return blocked('Outside the Etihad flight search.')
  const op = command?.op
  if (!['observe','cookies','more','details','close','view','basic','ack','continue','keepbasic'].includes(op))
    return blocked('Unsupported flight action.')
  if (!document.body) return op==='observe'?{state:'loading'}:blocked('The flight page changed. Inspect again.')
  const clean = s => String(s || '').replace(/[\u200b-\u200f\ue000-\uf8ff]/g,' ').replace(/\s+/g,' ').trim()
  const text = n => clean(n?.innerText)
  const label = n => {
    const ids=clean(n?.getAttribute('aria-labelledby')).split(' ').slice(0,8)
    const referenced=ids[0] && clean(ids.map(id=>document.getElementById(id)?.textContent).join(' '))
    return clean(n?.getAttribute('aria-label')) || referenced || text(n) || clean(n?.title)
  }
  const visible = n => {
    if (!n?.isConnected || !n.getClientRects().length ||
        n.closest('[hidden], [inert], [aria-hidden="true"]')) return false
    const css = getComputedStyle(n)
    return css.display !== 'none' && css.visibility === 'visible' && css.opacity !== '0'
  }
  const nodes = (root,selector) => [...root.querySelectorAll(selector)].filter(visible)
  // Split adjacent inline labels such as the currency and the number. Only
  // read rendered text runs, without touching input values or hidden markup.
  const words = root => {
    if (!root) return ''
    const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT)
    const range=document.createRange(), out=[]
    let node, seen=0
    while((node=walker.nextNode()) && ++seen<=2000) {
      const piece=clean(node.nodeValue)
      if(!piece || node.parentElement.closest('script,style,input,textarea,select,[contenteditable=true]') ||
         !visible(node.parentElement)) continue
      range.selectNodeContents(node)
      if(range.getClientRects().length) out.push(piece)
    }
    return seen>2000 ? '' : out.join(' ')
  }
  const buttons = 'button,[role="button"],a,[role="link"]'
  const only = a => a.length === 1 ? a[0] : null
  const exact = (n,name) => label(n) === name || text(n) === name
  const named = (root,name) => nodes(root,buttons).filter(n => exact(n,name))
  const leaf = (root,name) => only(nodes(root,'*').filter(n => text(n) === name &&
    ![...n.children].some(c => text(c) === name && visible(c))))
  const ancestor = (n,accept,read=text) => {
    for(let a=n, i=0; a && i<20; a=a.parentElement,i++)
      if(accept(a,read(a))) return a
    return null
  }
  const hittable=el=>{
    if(!visible(el))return false
    const r=el.getBoundingClientRect()
    return r.width>0 && r.height>0 && el.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2))
  }
  const available = el => visible(el) && !el.disabled &&
    !el.closest('[disabled],[aria-disabled=true],[aria-busy=true],[download],a[href],form,[form],[formaction],[contenteditable=true],input:not([type=checkbox]),select,textarea')
  const canReach = el => {
    if(!available(el))return false
    if(!hittable(el))el.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'})
    return available(el) && hittable(el)
  }
  const click = el => {
    if(!available(el))return blocked('Flight control unavailable.')
    if(!canReach(el))return blocked('Flight control is obscured.')
    el.click()
    return {state:'acted'}
  }
  const captures = (s,re) => Array.from(s.matchAll(re), m => m[1])
  const times = s => captures(s,/\b([01]?\d:[0-5]\d|2[0-3]:[0-5]\d)\b/g).map(t=>t.padStart(5,'0'))
  const codes = s => captures(s,/\b([A-Z]{3})\b/g).filter(c=>!['USD','USB','GMT','UTC','NEW'].includes(c))
  const numbers = s => captures(s,/\b(EY\s*\d{1,4})\b/gi).map(n=>n.toUpperCase().replace(/\s/g,''))
  const dates = s => captures(s,/\b(\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec))\b/g)
  const usd = s => {
    const m=s.match(/\bUSD\s*([\d,]+(?:\.\d{1,2})?)(?![\d.])/i)
    const v=m?Number(m[1].replace(/,/g,'')):0
    return v>0 && v<100000 ? v : null
  }
  const duration = s => {
    const m=s.match(/\b(?:(\d+)\s*(?:days?|d)\s*)?(\d+)\s*(?:hours?|hrs?|h)\s*(?:(\d+)\s*(?:minutes?|mins?|m))?\b/i)
    return m ? Number(m[1]||0)*1440+Number(m[2])*60+Number(m[3]||0) : null
  }
  const itinerary = s => {
    const [departure,arrival,...other]=times(s), [origin,destination]=codes(s)
    const stops=/\b(?:non[ -]?stop|direct)\b/i.test(s)?0:Number(s.match(/\b(\d+)\s*stops?\b/i)?.[1])
    const days=Number(s.match(/\+\s*([1-4])\b/)?.[1]||0)
    const minutes=duration(s)
    if(!departure || !arrival || other.length || !destination || origin===destination ||
       !Number.isInteger(stops) || !minutes) return null
    return {origin,destination,departure,arrival,minutes,days,stops}
  }
  const body=text(document.body)
  if(/(?:verify|confirm) (?:that )?(?:you are|you're) (?:a )?(?:human|real user)|are you a robot|access denied|captcha|unusual traffic|security challenge|unable to process your request|too many requests|sign in to continue|verification code/i.test(body) ||
     nodes(document,'input[type=password],input[autocomplete=one-time-code],iframe[src*="captcha" i],iframe[src*="challenges.cloudflare.com" i],form[action*="captcha" i]').length)
    return blocked('Etihad requires attention or declined the request.')
  const summary=/\bGuest information\b|\bFare summary\b/i.test(body)
  if(/\b(?:Pay now|Payment details|Confirm booking|Complete booking|Enter your card)\b/i.test(body))
    return blocked('Beyond the flight selection page.')

  // A banner can prevent the airline from rendering any flight headings.
  // Re-identify a unique non-submitting Close button on every observation
  // and again before a click. Never accept consent or dismiss a challenge.
  const dialogs=nodes(document,'dialog,[role="dialog"],[aria-modal="true"]')
  const candidates=summary ? [] : nodes(document,'[role="region"],[role="dialog"],dialog,[aria-label="Cookie banner"]')
    .filter(n=>/cookie (?:settings|policy)/i.test(text(n)))
    .flatMap(n=>nodes(n,'button,[role="button"]').filter(b=>label(b)==='Close' &&
      !b.closest('a[href],form,[form],[formaction],[disabled],[aria-disabled=true],[download],[contenteditable=true]') &&
      !/accept|allow|agree|consent|reject|continue|save/i.test(text(b)) && dialogs.every(d=>d.contains(b))))
  const cookie=only([...new Set(candidates)])
  if(op==='cookies') return cookie?click(cookie):blocked('No cookie notice to dismiss.')
  if(cookie && op!=='observe') return blocked('Dismiss the cookie notice before continuing.')
  const result = obj => op==='observe' ? {...obj,cookies:!!cookie} : blocked('The observed flight state changed.')
  const loading = reason => result({state:'loading',reason})

  // A fare total is the last readable state. No command, including Continue,
  // is allowed on the guest, payment, extras or other downstream pages.
  if(summary) {
    if(op!=='observe') return blocked('Stopped at the price summary.')
    const anchor=only(named(document,'Price breakdown'))||leaf(document,'Fare summary')
    const root=ancestor(anchor,(n,s)=>/Fare summary/i.test(s)&&times(s).length===4,words)
    const s=words(root), amount=s.split(/Fare summary/i).pop()
    const total=amount.split(/\b(?:grand )?total(?: price| amount)?\b/i)
    const value=total.length===2 && (total[1].match(/\bUSD\s*[\d,]/gi)||[]).length===1 ? usd(total[1]):null
    const parts=s.split(/\bBasic\b/i)
    if(!anchor)return loading('Waiting for the fare summary heading.')
    if(!root)return loading('Waiting for the fare summary with four journey times.')
    if(parts.length!==3)return loading('Waiting for two Basic fares.')
    if(!value)return loading('Waiting for a single USD total.')
    if(!/Including (?:all )?taxes|taxes (?:and fees )?included/i.test(amount)) return loading('Waiting for confirmation that taxes are included.')
    const flights=parts.slice(0,2).map(p=>{
      const leg=itinerary(p), date=dates(p)[0]
      return leg && date ? {...leg,date} : null
    })
    if(!flights.every(Boolean)) return loading('Waiting for the itinerary summary.')
    return result({state:'summary',usd:value,flights})
  }
  // Some itineraries show a baggage reminder with a single Continue
  // button, without a fare change or checkbox. Only accept this exact
  // public information state. A different modal must be inspected again.
  const notice=only(dialogs.filter(d=>dialogs.every(other=>d.contains(other))))
  if(notice){
    const s=text(notice)
    const proceed=only(nodes(notice,'button,[role=button]').filter(b=>/^continue$/i.test(text(b)||label(b))))
    if(proceed &&
       /\bselected\b.{0,28}\bBasic\b/i.test(s) && /\bchecked baggage\b/i.test(s) &&
       !/\b(?:pay|purchase|book now|confirm booking|subscribe|agree|consent|accept|terms|value|upgrade|comfort|deluxe|charge my|USD)\b|[$€£]/i.test(s+' '+label(proceed)) &&
       !notice.querySelector('input,textarea,select,form,[role=checkbox],[role=radio]') &&
       !proceed.closest('[form],[formaction]') &&
       nodes(notice,'button,[role=button]').every(n=>n===proceed||/^close\b/i.test(text(n))||/^close\b/i.test(label(n)))) {
      // The overlay fades in while the outbound cards are still
      // rendering. Poll passively until the button owns its hit target.
      if(proceed.disabled||!hittable(proceed))return loading('Waiting for the baggage reminder to settle.')
      if(op==='keepbasic')return click(proceed)
      return result({state:'notice'})
    }
    if(/\bselected\b.{0,28}\bBasic\b/i.test(s) && /\bchecked baggage\b/i.test(s) && !/Continue with Basic|basic fare restrictions/i.test(s))
      return loading(proceed?'Unexpected control or conditions in Basic notice.':'Waiting for the baggage notice control.')
  }
  if(/\bselected\b.{0,28}\bBasic\b/i.test(body)&&/\bchecked baggage\b/i.test(body)&&!/\bContinue with Basic\b/i.test(body)&&!notice)
    return loading(dialogs.length?'Multiple flight notices are open.':'Waiting for the flight notice to become visible.')
  // The upgrade comparison may show only the Value action until
  // the separate Basic-only acknowledgement is checked. Never use the
  // upgrade button as a substitute for an explicit Basic action.
  const basicTerms=/\baccept (?:the )?(?:economy )?basic fare restrictions\b/i
  const basicChoice=/^continue with (?:economy )?basic(?: fare)?$/i
  const restriction=only(dialogs.filter(n=>{
    const s=words(n)+' '+text(n)
    return basicTerms.test(s)&& /\bBasic\b/i.test(s)&&
      (/Continue with (?:Economy )?Basic/i.test(s)||(/\bValue\b/i.test(s)&&/\bBaggage\b/i.test(s)&&!!usd(s)))
  }))
  if(restriction) {
    const boxes=nodes(restriction,'[role="checkbox"],input[type="checkbox"]')
    const box=only(boxes.filter(b=>!boxes.some(other=>b!==other&&b.contains(other))))
    if(!box)return loading('Waiting for a single Basic fare checkbox.')
    const terms=only([...(box.labels||[])].filter(visible))||box.closest('label')||box
    const caption=clean(text(terms)+' '+label(box))
    if(!basicTerms.test(caption)||
       /\b(?:pay|buy|add|value|consent|subscribe|agree|upgrade|charge|book|marketing|terms|USD)\b|[$€£]/i.test(caption))
      return loading('Waiting for a separate Basic fare acknowledgement.')
    const accepted=box.checked===true || box.getAttribute('aria-checked')==='true'
    if(op==='ack'&&!accepted)return click(hittable(box)?box:terms)
    if(accepted){
      const candidates=nodes(restriction,buttons).filter(b=>basicChoice.test(text(b)||label(b))&&basicChoice.test(label(b)))
      const next=candidates.length?only(candidates):leaf(restriction,'Continue with Basic')
      if(!next||(!candidates.length&&next.closest(buttons))||!hittable(next)||next.closest('[disabled],[aria-disabled=true]'))
        return loading('Waiting for an explicit Continue with Basic control.')
      if(op==='continue')return click(next)
    }
    return result({state:'restriction',accepted})
  }
  const detail=dialogs.find(n=>/Departs on/i.test(text(n)) && /Arrives on/i.test(text(n))) ||
    ancestor(named(document,'Close').find(n=>n!==cookie),(n,s)=>/Departs on/i.test(s)&&/Arrives on/i.test(s))
  if(detail) {
    if(op==='close') return click(only(named(detail,'Close')))
    const desc=words(detail), fs=numbers(desc), t=times(desc)
    const airports=captures(desc,/\bAirport,?\s+([A-Z]{3})\b/g)
    const d=dates(desc.slice(desc.search(/\d\d?:\d\d/)))
    if(!fs.length || fs.length>4 || t.length!==2*fs.length || airports.length!==t.length || d.length!==t.length)
      return loading('Incomplete flight details.')
    const legs=fs.map((flight,i)=>({flight,origin:airports[2*i],destination:airports[2*i+1],
      departure:t[2*i],arrival:t[2*i+1],departureDate:d[2*i],arrivalDate:d[2*i+1]}))
    const transfers=desc.split(/Connection\s*:\s*/i).slice(1).map(s=>{
      const span=s.split(/\d\d?:\d\d/)[0]
      return duration(span)||Number(span.match(/^(\d+)\s*min/i)?.[1])
    })
    if(transfers.length===fs.length-1 && transfers.every(Number.isFinite))
      return result({state:'details',legs,layoverMinutes:transfers.reduce((a,b)=>a+b,0)})
    // Some layouts omit the connection label. Subtract the two dated local
    // clocks at the same airport. Swift independently checks the real year,
    // airport continuity, selected ticket, date offsets and each duration.
    if(transfers.length>legs.length-1)return loading('Ambiguous connection details.')
    const mins=s=>Number(s.slice(0,2))*60+Number(s.slice(3))
    const day=(s,year)=>{
      const [n,m]=s.split(' '),month='Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ').indexOf(m)
      const instant=new Date(Date.UTC(year,month,Number(n)))
      return instant.getUTCMonth()===month?instant.getTime()/86400000:NaN
    }
    let total=0
    for(let i=1;i<legs.length;i++){
      const a=legs[i-1],b=legs[i]
      if(a.destination!==b.origin)return loading('Different transfer airports.')
      const diff=mins(b.departure)-mins(a.arrival)
      const waits=[2000,2001].map(y=>{
        const next=/Dec$/.test(a.arrivalDate)&&/Jan$/.test(b.departureDate)
        return 1440*(day(b.departureDate,y+Number(next))-day(a.arrivalDate,y))+diff
      }).filter(n=>n>0&&n<2880)
      if(new Set(waits).size!==1||Number.isFinite(transfers[i-1])&&transfers[i-1]!==waits[0])
        return loading('Missing connection time.')
      total+=waits[0]
    }
    return result({state:'details',legs,layoverMinutes:total,connectionSource:'dated legs'})
  }

  const state=/\bReturn flight\b/i.test(body)?'return':/\bOutbound flight\b/i.test(body)?'outbound':null
  const basic=only(named(document,'Continue').flatMap(control=>{
    const card=ancestor(control,(n,s)=>/\bBasic\b/i.test(s) && /\bBaggage\b/i.test(s) && !!usd(s),words)
    if(!card || /\b(?:Value|Comfort|Deluxe|Business|Upgrade to)\b/i.test(words(card))) return []
    return [{control,card}]
  }))
  if(basic){
    const s=words(basic.card)
    if(op==='basic') return click(basic.control)
    return result({state:'fare',usd:usd(s),cabinOnly:/no checked (?:baggage|bags)/i.test(s)})
  }

  if(!state) return loading('Waiting for the airline to display results.')
  const controls=nodes(document,buttons)
  const selected=controls.find(n=>/Selected\.\s*Fare starting/i.test(label(n)))
  const date=label(selected).match(/\b(\d{1,2} [A-Z][a-z]{2} 20\d{2})\b/)?.[1]
  if(!date) return loading('Waiting for selected date.')
  const nextDay=nodes(document,'h1,h2,h3,h4,[role="heading"]').find(n=>/next day departure/i.test(text(n)))
  const sameDay=n=>!nextDay || !!(n.compareDocumentPosition(nextDay)&Node.DOCUMENT_POSITION_FOLLOWING)
  const offers=[]
  for(const details of controls.filter(n=>exact(n,'Details')&&sameDay(n))){
    const row=ancestor(details,(n,s)=>times(s).length===2 && numbers(s).length && /\bUSD\s*[0-9]/i.test(s) && /\bView\b/i.test(s),words)
    if(!row) continue
    const line=words(row), route=itinerary(line), flights=numbers(line)
    if(!route || flights.length!==route.stops+1 || /\b(?:sold out|not available|unavailable)\b/i.test(line.split(/\bUSD/i)[0])) continue
    const views=nodes(row,buttons).filter(n=>/\bView$/i.test(label(n)) || /^View$/i.test(text(n)))
    const view=views[0], value=usd(line)
    if(!view || !value || !/\bFrom\b/i.test(line)) continue
    const id=[state,date,route.origin,route.destination,flights.join('-'),route.departure,route.arrival,route.minutes,value].join('|')
    offers.push({details,view,offer:{id,flights,...route,usd:value}})
  }
  const more=only(controls.filter(n=>exact(n,'Show more flights')&&sameDay(n)))
  if(op==='more')return click(more)
  const minUSD=usd(label(selected))
  const chosen=()=>only(offers.filter(r=>r.offer.id===command.id))
  if(op==='observe' && command.prepare!==undefined){
    if(!['details','view'].includes(command.prepare))return blocked('Unknown flight control.')
    const row=chosen()
    if(!row && offers.some(r=>r.offer.id===command.id))return blocked('Selected flight is ambiguous.')
    // Hydration can leave a visible label underneath a blocking overlay.
    // Position the intended control and check its actual hit target. Never
    // fire a click from an observation, even if the card is already ready.
    if(cookie || !minUSD || !row || !available(row.details) || !available(row.view) ||
       !canReach(row[command.prepare]))return loading('Waiting for the selected flight control.')
  }
  if(op==='view'||op==='details'){
    if(command.reviewed!==undefined){
      if(!Array.isArray(command.reviewed) || command.reviewed.length!==offers.length ||
         minUSD!==command.minimum || !!more!==command.more ||
         offers.some(({offer:o},i)=>command.reviewed[i]!==[o.id,o.days,o.stops].join('|')))
        return blocked('The flight list changed before selection.')
    }
    const row=chosen()
    return row?click(row[op]):blocked('Selected flight changed or is ambiguous.')
  }
  if(!offers.length) return loading('Waiting for readable flight cards.')
  return result({state,date,minUSD,offers:offers.map(r=>r.offer),more:!!more})
})
