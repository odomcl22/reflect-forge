// Public route calendars only. The browser host chooses a date and a single
// action. Never follow links, open a flight row or invoke a price search.
(command => {
  'use strict'
  const block = {state:'blocked'}, wait = {state:'loading'}
  const {from,to,day,phase,previous}=command||{}
  if(window.top!==window || ![from,to].every(s=>/^[A-Z]{3}$/.test(s)) || from===to ||
     location.origin!=='https://www.flightconnections.com' ||
     location.pathname!=='/flights-from-'+from.toLowerCase()+'-to-'+to.toLowerCase() ||
     !/^20\d\d-\d\d-\d\d$/.test(day) || !['choose','read','close'].includes(phase))return block
  const date=new Date(day+'T00:00:00Z')
  if(!Number.isFinite(date.valueOf())||date.toISOString().slice(0,10)!==day)return block
  if(!document.body)return wait
  const text=n=>(n?.innerText||'').replace(/\s+/g,' ').trim()
  const body=text(document.body)
  if(/captcha|access denied|unusual traffic|(?:verify|confirm) (?:that )?you|are you (?:a )?(?:human|robot)|security challenge|checking your browser|just a moment/i.test(document.title+' '+body))
    return {state:'challenge'}
  const visible=n=>{
    if(!n?.isConnected||!n.getClientRects().length||n.closest('[hidden],[inert],[aria-hidden="true"]'))return false
    const style=getComputedStyle(n)
    return style.visibility==='visible'&&style.opacity!=='0'&&style.display!=='none'
  }
  const all=(root,selector)=>[...root.querySelectorAll(selector)].filter(visible)
  const one=a=>a.length===1?a[0]:null
  const get=(root,selector)=>one(all(root,selector))
  const click=(n,state)=>{
    if(!visible(n)||n.closest('a,form,input,select,button,textarea,[disabled],[aria-disabled=true],.-disabled-,[contenteditable=true]'))return block
    n.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'})
    const r=n.getBoundingClientRect(), hit=document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)
    if(!visible(n)||!hit||!n.contains(hit))return wait
    n.click()
    return {state,month:shown}
  }
  if(!body.includes('from '+from+' to '+to))return wait
  const section=one(all(document,'.route-page-airline-schedule').filter(n=>/^Etihad Airways flight schedule\b/i.test(text(n))))
  if(!section)return wait
  const calendar=get(section,'.schedule-calendar')
  if(!calendar)return wait
  const title=text(get(calendar,'.datepicker--nav-title'))
  const parts=title.match(/^([A-Za-z]+) (20\d\d)$/)
  const month=parts?'January February March April May June July August September October November December'.split(' ').indexOf(parts[1]):-1
  if(month<0)return wait
  const shown=12*Number(parts[2])+month, target=12*date.getUTCFullYear()+date.getUTCMonth()
  const popups=all(document,'.schedule-window')
  if(phase==='choose'&&popups.length)return wait
  if(shown===previous)return wait
  if(shown!==target){
    if(phase!=='choose'||target<shown||target-shown>12)return block
    const arrows=calendar.querySelectorAll('.datepicker--nav-action')
    return arrows.length===2?click(arrows[1],'next'):block
  }
  const cell=one(all(calendar,'.datepicker--cell-day').filter(n=>!n.classList.contains('-other-month-')&&text(n)===String(date.getUTCDate())))
  if(!cell)return wait
  if(!cell.matches('.active')||cell.matches('.-disabled-'))return {state:'empty'}
  if(phase==='choose')return click(cell,'selected')
  const popup=one(popups)
  if(!popup||!cell.matches('.target-clicked'))return wait
  const format=fields=>date.toLocaleDateString('en-US',{timeZone:'UTC',...fields})
  if(text(get(popup,'.schedule-window-title-lg'))!==format({month:'short',day:'numeric'}) ||
     text(get(popup,'.schedule-window-title-sm'))!==format({weekday:'long'}))return block
  if(phase==='close')return click(get(popup,'.schedule-window-close'),'closed')
  const duration=all(document,'.route-page-info-row').map(text).find(s=>s.startsWith('Flight time '))
  const m=duration?.match(/^Flight time (\d+) hours?(?: and (\d+) minutes?)?$/)
  if(!m)return block
  const rows=all(popup,'.schedule-table-body .schedule-table-row')
  if(!rows.length)return wait
  const flights=[]
  for(const row of rows){
    const flight=text(get(row,'.flightno')).replace(/\s+/g,'')
    if(!/^EY\d{1,4}$/.test(flight)||text(get(row,'.airline'))!=='Etihad Airways')continue
    const departure=text(get(row,'.dep')),arrival=text(get(row,'.des'))
    if(![departure,arrival].every(t=>/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(t)))continue
    flights.push({flight,departure,arrival})
  }
  return flights.length?{state:'read',from,to,day,minutes:60*Number(m[1])+Number(m[2]||0),flights}:{state:'empty'}
})
