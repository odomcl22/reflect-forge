// The public JFK–BKK form is a separate, tightly scoped fallback. Each call
// inspects the current form and can press one control. Stop upon submission.
(command => {
  'use strict'
  const blocked=reason=>({state:'blocked',reason}), loading=reason=>({state:'loading',reason})
  if(window.top!==window || location.origin!=='https://www.etihad.com' ||
     !/^\/en-us\/flights\/flights-from-new-york-to-bangkok\/?$/.test(location.pathname))
    return blocked('Unexpected airline route page.')
  const valid=s=>typeof s==='string' && /^20\d\d-\d\d-\d\d$/.test(s) && Number.isFinite(Date.parse(s)) &&
        new Date(s).toISOString().slice(0,10)===s
  if(!valid(command?.start) || !valid(command?.end) || !(command.start<command.end))
    return blocked('Invalid round-trip dates.')
  if(!document.body) return loading('Waiting for the route page.')
  const clean=s=>(s||'').replace(/[\s\u200b-\u200f]+/g,' ').trim()
  const text=n=>clean(n.innerText)
  const label=n=>clean(n.getAttribute('aria-label'))||text(n)
  const visible=n=>{
    if(!n?.isConnected||!n.getClientRects().length||n.closest('[hidden],[inert],[aria-hidden=true]'))return false
    const style=getComputedStyle(n)
    return style.visibility==='visible'&&style.opacity!=='0'&&style.display!=='none'
  }
  const one=a=>a.length===1?a[0]:null
  const active=e=>visible(e)&&!e.closest('[aria-disabled=true],[disabled],a[href],[download],[contenteditable=true]')
  const press=(e,reason,submit=false)=>{
    if(!active(e) || (!submit&&e.form&&e.type==='submit'))return blocked('The requested search control is unavailable.')
    e.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'})
    const rect=e.getBoundingClientRect(), hit=document.elementFromPoint(rect.left+rect.width/2,rect.top+rect.height/2)
    if(!active(e)||!hit||!e.contains(hit))return loading('Waiting for the search control to be visible.')
    e.click()
    return {state:submit?'submitted':'acted',reason}
  }
  if(/(?:verify|confirm) (?:that )?(?:you are|you're) (?:a )?(?:human|real user)|access denied|captcha|unusual traffic|security challenge/i.test(text(document.body)))
    return blocked('Etihad requires attention or declined the request.')
  const controls=[...document.querySelectorAll('button,[role=button],[role=gridcell]')].filter(visible)
  const find=name=>one(controls.filter(n=>label(n)===name||text(n)===name))
  const close=one(controls.filter(n=>label(n)==='Close'&&/cookie (?:policy|settings)/i.test(text(n.closest('[role=dialog],[role=region],[aria-label="Cookie banner"]')||n))))
  if(close)return press(close,'Dismiss cookie notice')
  const search=find('Search Flights')
  if(!search)return loading('Waiting for the Etihad search form.')
  const before=controls.slice(0,controls.indexOf(search))
  const route=(re)=>one(before.filter(b=>re.test(label(b))))
  if(!route(/^Clear From New York, JFK,/i)||!route(/^Clear To Bangkok, BKK,/i)||
     !route(/(?:^|, )Round-trip$/)||!route(/(?:^|, )1 Passenger, Economy$/))
    return blocked('Unable to verify JFK to BKK, one passenger, round-trip economy.')
  const months='Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ')
  const display=iso=>iso.slice(8)+' '+months[Number(iso.slice(5,7))-1]+' '+iso.slice(2,4)
  const iso=s=>{
    const m=s.match(/^(\d{1,2}) ([A-Z][a-z]{2}) (\d\d)(?:,|$)/)
    if(!m)return ''
    const d='20'+m[3]+'-'+String(months.indexOf(m[2])+1).padStart(2,'0')+'-'+m[1].padStart(2,'0')
    return valid(d)?d:''
  }
  const fields=before.filter(n=>n.getAttribute('role')!=='gridcell'&&(iso(text(n))||text(n)==='DD MMM YY'))
  if(fields.length!==2)return loading('Waiting for departure and return fields.')
  const [departure,back]=fields
  const cells=before.filter(n=>iso(label(n))&&(n.getAttribute('role')==='gridcell'||label(n).includes(',')))
  const startOK=iso(text(departure))===command.start, endOK=iso(text(back))===command.end
  if(!cells.length){
    if(!startOK)return press(departure,'Open departure date')
    if(!endOK)return press(back,'Open return date')
    if(!active(search)||fields.some(n=>n.getAttribute('aria-expanded')==='true'))return loading('Waiting for the date picker to close.')
    // The public route uses a plain button. Do not submit other forms, even
    // if a new site layout reuses the same Search Flights label.
    if(search.tagName!=='BUTTON'||search.form||search.hasAttribute('formaction')||search.closest('form'))
      return blocked('Unexpected flight search control.')
    return press(search,'Search the verified itinerary',true)
  }
  if(startOK&&endOK)return press(find('Done')||departure,'Confirm trip dates')
  const target=startOK?command.end:command.start
  const day=one(cells.filter(n=>iso(label(n))===target&&Number(text(n))===Number(target.slice(8))))
  if(day)return press(day,'Choose '+display(target))
  const shown=cells.map(n=>iso(label(n))).sort()
  if(target>shown.at(-1))return press(find('fc-booking-date-selector-next-month'),'Next month')
  if(target<shown[0])return press(find('fc-booking-date-selector-previous-month'),'Previous month')
  return blocked('No unique matching calendar date.')
})
