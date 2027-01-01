// One visible, reversible form action per inspection, or one verified search.
// Chrome runs this in a private isolated world on the approved Google document.
(command => {
  'use strict'
  const {from,to,start,end}=command||{}
  const blocked=reason=>({state:'blocked',reason}), loading=reason=>({state:'loading',reason})
  if(window!==window.top||location.origin!=='https://www.google.com'||
     !/^\/travel\/flights(?:\/search)?\/?$/.test(location.pathname))
    return blocked('Outside the Google Flights search form.')
  const valid=s=>typeof s==='string'&&/^20\d\d-\d\d-\d\d$/.test(s)&&
    Number.isFinite(Date.parse(s))&&new Date(s).toISOString().slice(0,10)===s
  if(![from,to].every(s=>typeof s==='string'&&/^[A-Z]{3}$/.test(s))||from===to||
     !valid(start)||!valid(end)||start>=end)
    return blocked('Invalid airport pair or round-trip dates.')
  if(!document.body)return loading('Waiting for Google Flights.')
  const clean=s=>(s||'').replace(/[\s\u200b-\u200f]+/g,' ').trim()
  const label=n=>clean(n.getAttribute('aria-label'))||clean(n.innerText)
  const visible=n=>{
    if(!n?.isConnected||!n.getClientRects().length||n.closest('[hidden],[inert],[aria-hidden=true]'))return false
    const style=getComputedStyle(n)
    return style.visibility==='visible'&&style.opacity!=='0'&&style.display!=='none'
  }
  const nodes=(sel,root=document)=>[...root.querySelectorAll(sel)].filter(visible)
  const one=a=>a.length===1?a[0]:null
  const named=(sel,name,root)=>one(nodes(sel,root).filter(n=>label(n)===name))
  const usable=n=>visible(n)&&!n.closest('a[href],[download],form,[form],[formaction],[disabled],[aria-disabled=true],[contenteditable=true]')
  const press=(n,reason,mark)=>{
    if(!usable(n))return blocked('The requested search control is unavailable.')
    n.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'})
    const r=n.getBoundingClientRect(),hit=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)
    if(!usable(n)||!hit||!n.contains(hit))return loading('Waiting for the flight control to be visible.')
    if(mark)document[mark]=true
    n.click()
    return loading(reason)
  }
  const text=clean(document.body.innerText)
  if(/captcha|unusual traffic|are you a robot|(?:verify|confirm) (?:that )?(?:you are|you're) (?:a )?(?:human|real user)|security challenge|access denied|before you continue to google|sign in to continue|service unavailable/i.test(text)||
     nodes('input[type=password]').length)
    return blocked('Google Flights requires attention or is unavailable.')
  // A stale SPA can keep a visible form or old cards below a refusal.
  // Check this before filling, pressing Search, retrying or reading results.
  if(/too many requests|rate limit|try again later|unusual traffic/i.test(text))return blocked('Google Flights is limiting searches. No retry was submitted.')
  // Some Google variants render flight results directly on /travel/flights
  // from a public query, without ever changing the URL to /search.
  const button='button,[role=button]'
  const filtered=named(button,'Etihad, Airlines, Selected')
  const airlines=named(button,'Airlines, Not selected')
  const fareRows=nodes('[role=link],[role=button],button').some(n=>/^From [\d,.]+ US dollars round trip total\./i.test(label(n)))
  const listed=/\b(?:departing|returning) flights\b/i.test(text)&&/\bround trip\b/i.test(text)&&/\$\s*\d/.test(text)
  const results=/\/search\/?$/.test(location.pathname)||!!filtered||!!airlines||fareRows||listed
  const dialogs=nodes('[role=dialog],dialog[open]'),dialog=one(dialogs)
  if(dialogs.length){
    if(!dialog)return blocked('Multiple dialogs require manual review.')
    const origin=label(dialog)==='Enter your origin'
    if(results||(!origin&&label(dialog)!=='Enter your destination'))
      return blocked('Google Flights needs manual review.')
    const airport=origin?from:to
    const field=named('input[role=combobox]',origin?'Where from?':'Where to?',dialog)
    if(!field||document.activeElement!==field)return loading('Waiting for the airport picker.')
    if(!usable(field)||field.readOnly)return blocked('The airport control is unavailable.')
    if(field.value!==airport){
      field.value=airport
      field.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:airport}))
      return loading('Find the requested airport.')
    }
    const matches=nodes('[role=option]',dialog).filter(n=>label(n).endsWith(' ('+airport+')'))
    if(matches.length>1)return blocked('Ambiguous airport suggestions.')
    return matches.length?press(matches[0],'Choose the exact airport.'):loading('Waiting for the airport suggestion.')
  }
  const dayMatches=(field,iso)=>{
    const day=new Date(iso+'T00:00:00Z'),value=clean(field.value)
    return ['short','long'].some(size=>{
      const display=day.toLocaleDateString('en-US',{weekday:size,month:size,day:'numeric',timeZone:'UTC'})
      return value===display||value===display+', '+iso.slice(0,4)
    })
  }
  const departure=named('input','Departure'),back=named('input','Return')
  if(!departure||!back||!departure.value||!back.value)return loading('Waiting for the requested dates.')
  if(!dayMatches(departure,start)||!dayMatches(back,end))return blocked('Google Flights did not confirm the requested dates.')
  if(!named('[role=combobox]','Round trip')||!named('[role=combobox]','Economy'))
    return blocked('Could not confirm round-trip economy.')
  // The closed picker abbreviates the accessible name after airport selection.
  // Require one unique passenger control across both variants.
  const people=nodes(button).map(label).filter(s=>/^\d+ passengers?\b/.test(s))
  if(!/^1 passenger(?:, change number of passengers\.)?$/.test(one(people)||''))
    return blocked('Google Flights did not confirm one passenger.')
  for(const [prompt,code] of [['Where from?',from],['Where to?',to]]){
    const field=one(nodes('input[role=combobox]').filter(n=>label(n).startsWith(prompt)))
    if(!field)return loading('Waiting for the airport controls.')
    if(!label(field).endsWith(' '+code)){
      if(results && label(field)===prompt && !field.value)
        return loading('Waiting for Google Flights to restore the requested airports.')
      if(results)return blocked('The result airports differ from the requested route.')
      return press(field,'Open the airport picker.')
    }
  }
  if(!results){
    // A slow SPA transition must never submit twice. This marker belongs to
    // this document in Chrome's isolated script world and dies with the tab.
    const sent=Symbol.for('forge.googleFlights.submitted')
    const search=named(button,'Search')
    if(document[sent]||!search)return loading('Waiting for Google Flights results.')
    return press(search,'Search the verified itinerary.',sent)
  }
  // Airline filters can be hover-only. Inspect public rows directly. The
  // results reader validates Etihad labels and exact EY leg numbers again
  // before any selection. No mixed-airline data is sent to the model.
  // The count in the live region can disappear before Chrome's next read.
  // Treat it only as an additional readiness signal. The results reader
  // independently validates carrier, traveler, class, route, dates and USD.
  if(/something went wrong|trouble loading|could(?: not|n.t) load|error (?:loading|fetching)/i.test(text)){
    const retry=one(nodes(button).filter(n=>/^(?:Try again|Retry|Reload)$/.test(label(n))||
      /^(?:Try again|Retry|Reload)$/.test(clean(n.innerText))))
    const retried=Symbol.for('forge.googleFlights.retry')
    if(retry&&command.mayRetry===true&&!document[retried]){
      // A browser navigation to the SPA's address can silently open a
      // blank form. Keep the approved selections in the same document
      // and let its single visible retry control repeat the search.
      const result=press(retry,'Retry the same public search after a loading error.',retried)
      if(document[retried])result.retried=true
      return result
    }
    return loading('Google Flights reported a problem loading the search.')
  }
  if(/no (?:matching )?flights (?:found|available)|no results found/i.test(text))
    return loading('No flights are displayed for this search.')
  if(fareRows||listed||((filtered||airlines)&&/\b\d+\+? results? returned\./.test(text)))return {state:'ready'}
  return loading('Waiting for flight results.')
})
