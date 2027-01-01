'use strict'
// Exercise the packaged reader against a local rendered fixture. No provider,
// account, or live inventory. Only the harness supplies a synthetic location.
const {spawnSync}=require('node:child_process')
const {readFileSync,writeFileSync,mkdtempSync,rmSync,existsSync}=require('node:fs')
const {tmpdir}=require('node:os')
const {join}=require('node:path')
const {pathToFileURL}=require('node:url')
const assert=require('node:assert/strict')
const reader=readFileSync(join(__dirname,'../Runtime/etihad.js'),'utf8')
const formReader=readFileSync(join(__dirname,'../Runtime/etihad-form.js'),'utf8')
const chrome='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
if(!existsSync(chrome)){
  console.log('SKIP  Etihad adapter fixture requires Google Chrome')
  process.exit(0)
}
function fixture(make,makeForm){
  const main=document.querySelector('main')
  const read=make(new URL('https://digital.etihad.com/book/cart-new/upsell/0/upsell'))
  const see=()=>read({op:'observe'})
  const set=html=>{main.innerHTML=html}
  const clicks=[]
  document.addEventListener('click',e=>{clicks.push(e.target.id)})
  let count=0
  const check=(ok,note)=>{if(!ok)throw Error(note);count++}
  const action=(op,id)=>read({op,id}).state
  const no=(op,id)=>check(action(op,id)==='blocked','Should have blocked '+op)
  const yes=(op,target,id)=>check(action(op,id)==='acted'&&clicks.at(-1)===target,'Unexpected action '+op)
  const card='<article><div>+1 Departure <time>07:15</time> ABC 1 stop 13h 05m Arrival +1 day DEF <time>21:35</time> <button id="detail">Details</button><ul><li>EY 321</li><li>EY 987</li></ul></div>'+
    '<div role="button" aria-label="From USD 616 View"><span>From USD 616</span> <button id="econ">View</button></div>'+
    '<button id="business">From USD 3,562 View</button></article>'
  const heading='<button aria-label="Selected. Fare starting from USD 615.65 available on Tuesday 07 Mar 2028">7 Mar</button> <h1>Outbound flight</h1>Economy Business '
  const list=heading+card+'<button id="more">Show more flights</button><h3>Next day departure on 08, Mar</h3>'+card.replace('616','303')
  const modal='<div role="dialog"><button id="close" aria-label="Close">X</button>Departs on Tuesday 07 Mar 2028 Arrives on Wednesday 08 Mar 2028 Total duration: 13 hrs 05 mins '+
    '07:15 07 Mar Test Airport, ABC Terminal 1 Duration: 4h 45m EY 321 Etihad Equipment USB charging 12:30 07 Mar Stop International Airport, ZZZ Terminal A '+
    'Connection: 2 hours 20 mins 14:50 07 Mar Stop International Airport, ZZZ Terminal A EY 987 Etihad 21:35 08 Mar End Airport, DEF</div>'
  const upsell='<div role="dialog"><h1>We have more suitable fares for your trip!</h1> Selected Basic USD 616 <p>Recommended Value USD + 49</p>'+
    '<label><input type="checkbox" id="accept">Accept basic fare restrictions</label><div id="proceed">Continue with Basic</div><div>Upgrade to Value fare</div></div>'
  const tier='<section>Basic USD616 For all guests <button id="basic">Continue</button><p>Baggage</p><p>No checked baggage</p></section>'+
    '<section>Value USD+49 <button>Choose</button></section><button>Upgrade to Business Continue</button>'
  const summary='<div><h2>Guest information</h2><input type="text" value="DO NOT SHARE"><button>Continue</button></div>'+
    '<div>Summary <button>Flight details</button> Tue, 07 Mar +1 day Departure Tue 7 Mar 07:15 ABC 1 stop 13h 05m Arrival +1 day 21:35 DEF Economy Basic '+
    'Thu, 16 Mar +2 days Departure Thu 16 Mar 22:55 DEF 1 stop 27h 00m Arrival +2 days 11:20 ABC Economy Basic Guests Adult (1) Fare summary Total: Including taxes USD1,114.30 '+
    '<button>Price breakdown</button></div>'
  try{
    set('')
    check(see().state==='loading','Wait for SPA content')
    for(const address of ['https://example.org/book/search','http://digital.etihad.com/book/search','https://digital.etihad.com/other']){
      check(make(new URL(address))({op:'observe'}).state==='blocked','Invalid origin or path')
    }
    set(list)
    const observed=see(), offer=observed.offers?.[0]
    check(observed.state==='outbound'&&observed.date==='07 Mar 2028'&&observed.minUSD===615.65,'Selected date or minimum')
    check(observed.more&&observed.offers.length===1,'Offer count or next day exclusion')
    check(offer.usd===616 && offer.flights.join(',')==='EY321,EY987' && offer.stops===1,'Flight selection')
    check(offer.origin==='ABC'&&offer.destination==='DEF'&&offer.minutes===785&&offer.days===1,'Duration or route')
    no('purchase');no('basic');no('view','bogus')
    const probe=prepare=>read({op:'observe',prepare,id:offer.id}).state
    const checked=op=>read({op,id:offer.id,minimum:observed.minUSD,more:observed.more,
      reviewed:observed.offers.map(o=>[o.id,o.days,o.stops].join('|'))}).state
    const beforeProbes=clicks.length
    set(heading)
    check(probe('details')==='loading','No action before the card arrives')
    set(list.replace('id="detail"','id="detail" disabled'))
    check(probe('details')==='loading','Wait for hydration to enable the button')
    check(checked('details')==='blocked','A stale disabled button cannot be clicked')
    set(list.replace('<article>','<article aria-busy="true">'))
    check(probe('details')==='loading','Wait for the card to finish updating')
    set(list.replace('role="button"','role="button" aria-disabled="true"'))
    check(probe('view')==='loading','Disabled fare view')
    set(list.replace('id="detail"','id="detail" form="payment"'))
    check(probe('details')==='loading'&&checked('details')==='blocked','No form action')
    set(list+'<aside></aside>')
    Object.assign(main.querySelector('aside').style,{position:'fixed',inset:'0',zIndex:'9999'})
    check(probe('details')==='loading'&&probe('view')==='loading','Wait for an overlay to disappear')
    main.querySelector('aside').remove()
    check(probe('details')==='outbound'&&probe('view')==='outbound','Both controls are now reachable')
    check(probe('basic')==='blocked','Unsupported probe')
    set(heading+card+card)
    check(probe('details')==='blocked','An ambiguous selection cannot be prepared')
    set(list.replace('615.65','615.90'))
    check(checked('details')==='blocked','New calendar minimum after last readiness check')
    set(list.replace('Show more flights','No more flights'))
    check(checked('details')==='blocked','New paging state after last readiness check')
    set(list.replace('<button id="more">',card.replaceAll('616','520')+'<button id="more">'))
    check(checked('view')==='blocked','A cheaper new card appeared before selection')
    set(list.replace('+1 day','+2 days').replace('+1 Departure','+2 Departure'))
    check(checked('details')==='blocked','New arrival offset after last readiness check')
    check(clicks.length===beforeProbes,'Probes and stale selections must never click')
    set(list)
    check(checked('details')==='acted' && clicks.length===beforeProbes+1,'One guarded click')
    yes('details','detail',offer.id)
    yes('more','more')
    check(action('view',offer.id)==='acted'&&clicks.at(-1)!=='business','Economy selection')
    set(list.replaceAll('616','683'))
    no('view',offer.id)
    set(heading+card+card)
    no('view',offer.id)
    set(heading+card.replace('<span>From USD 616</span>', '<span>From</span><span>USD</span><span>616</span>'))
    check(see().offers?.[0].usd===616,'Adjacent currency labels')
    set(heading+card.replace('13h 05m','13h').replace('1 stop','non-stop').replace('<li>EY 987</li>',''))
    check(see().offers?.[0].minutes===780&&see().offers[0].stops===0,'Nonstop')
    set('<div hidden>'+card+'</div>'+heading+card)
    check(see().offers?.length===1,'Do not inspect hidden duplicates')
    set(list.replace('Outbound flight','Return flight'))
    check(see().state==='return','Return list')
    no('view',offer.id)
    set(list+modal)
    const details=see()
    check(details.state==='details'&&details.layoverMinutes===140&&details.legs.length===2,'Details')
    check(details.legs[0].departureDate==='07 Mar'&&details.legs[1].arrivalDate==='08 Mar'&&details.legs[1].arrival==='21:35','Transfer dates')
    yes('close','close')
    no('view',offer.id)
    set(list+modal.replace('2 hours 20 mins','55 mins'))
    check(see().layoverMinutes===55,'Minutes-only connection')
    const noLabel=modal.replace('Connection: 2 hours 20 mins','Transfer at hub')
    set(list+noLabel)
    check(see().layoverMinutes===140 && see().connectionSource==='dated legs','Compute from dated hub clocks')
    set(list+noLabel.replace('12:30 07 Mar','23:30 07 Mar').replace('14:50 07 Mar','01:10 08 Mar'))
    check(see().layoverMinutes===100,'Overnight connection')
    set(list+noLabel.replace('12:30 07 Mar','23:30 31 Dec').replace('14:50 07 Mar','01:10 01 Jan'))
    check(see().layoverMinutes===100,'New Year connection')
    set(list+noLabel.replace('14:50 07 Mar','11:30 07 Mar'))
    check(see().state==='loading','Negative connection')
    set(list+noLabel.replace('Airport, ZZZ','Airport, ZZY'))
    check(see().state==='loading','Transfer airport mismatch')
    set(tier)
    check(see().state==='fare','Standalone Basic panel')
    set(heading+tier)
    check(see().state==='fare'&&see().usd===616&&see().cabinOnly,'Basic tier')
    yes('basic','basic')
    const notice='<div role="dialog">You selected Basic <button>Close</button> No checked baggage included. <button id="keep">Continue</button></div>'
    set(notice)
    check(see().state==='notice','Baggage notice')
    const overlay=main.appendChild(document.createElement('aside'))
    Object.assign(overlay.style,{position:'fixed',inset:'0',zIndex:'9999'})
    check(see().state==='loading','Wait for the animation to settle')
    no('keepbasic')
    main.querySelector('aside').remove()
    check(see().state==='notice','Revalidate the uncovered reminder')
    no('ack');no('continue');yes('keepbasic','keep')
    set('<div aria-modal="true">'+notice.replace('<button>Close','<button aria-label="Close dialog">close').replace('id="keep"','aria-label="Continue to return flights" id="keep"')+'</div>')
    yes('keepbasic','keep')
    set(notice.replace('id="keep"','aria-label="Continue to purchase" id="keep"'))
    no('keepbasic')
    for(const extra of ['Confirm booking','I agree to terms','USD 100','<input type="checkbox">','Upgrade','<button>Continue</button>','<button>Buy</button>']){
      set(notice.replace('included.',extra))
      no('keepbasic')
    }
    const comparison='<div role="dialog"><h2>Basic USD 616</h2>Baggage not included. Value USD + 49 '+
      '<label><input type="checkbox" id="terms">Accept basic fare restrictions</label><button id="value">Continue with Value</button></div>'
    set(comparison)
    check(see().state==='restriction'&&!see().accepted,'Show only Value before acknowledgement')
    no('continue');yes('ack','terms')
    check(see().state==='loading','Wait for Basic when only Value is offered')
    no('continue')
    main.querySelector('#value').insertAdjacentHTML('beforebegin','<button id="remain">Continue with Basic</button>')
    check(see().accepted,'Basic becomes available')
    yes('continue','remain')
    for(const change of [' and upgrade',' and consent',' and pay USD 20',' and marketing terms']){
      set(comparison.replace('restrictions','restrictions'+change))
      no('ack')
    }
    set(comparison.replace('<label>','Accept basic fare restrictions<label>').replace('id="terms">Accept basic fare restrictions','id="terms">Subscribe'))
    no('ack')
    set(upsell.replace('Selected Basic','Selected: Economy Basic').replace('<label>','<label role="checkbox">'))
    check(see().state==='restriction','Nested checkbox')
    set(upsell.replace('<label>','<label><input type="checkbox">'))
    check(see().state!=='restriction','Do not select ambiguous restrictions')
    set(heading+tier+upsell)
    check(see().state==='restriction'&&!see().accepted,'Restrictions')
    no('continue')
    yes('ack','accept')
    check(see().accepted,'Checked')
    no('ack')
    yes('continue','proceed')
    set(summary.replace('Fare summary','<h2>Fare summary</h2>').replace('<button>Price breakdown</button>',''))
    check(see().state==='summary','Fare summary heading anchor')
    set(summary.replace('USD1,114.30','USD1,114.30 and USD70'))
    check(see().state!=='summary','Multiple amounts after total')
    set(summary)
    const quote=see()
    check(quote.state==='summary'&&quote.usd===1114.30&&quote.flights[1].days===2,'Round-trip summary')
    check(!JSON.stringify(quote).includes('DO NOT SHARE'),'Guest information was exposed')
    for(const op of ['basic','continue','ack','view','more','keepbasic'])no(op)
    const privacy='<div role="dialog">Cookie Policy <button id="privacy">Close</button></div>'
    set(list+privacy)
    check(see().cookies,'Cookie dialog')
    yes('cookies','privacy')
    set(privacy)
    check(see().state==='loading' && see().cookies===true,'Banner appears before the first flight heading')
    no('more')
    yes('cookies','privacy')
    set('<div role="region">'+privacy+'</div>')
    check(see().cookies,'Nested banner refers to one Close button')
    yes('cookies','privacy')
    set(heading+privacy)
    check(see().state==='loading' && see().cookies===true,'Banner appears before any cards')
    set(list)
    no('cookies')
    check(see().state==='outbound'&&!see().cookies,'Banner removed and offers ready')
    for(const html of [summary+privacy,'Pay now'+privacy,privacy+privacy,
                      privacy.replace('<button','<button disabled'),
                      privacy.replace('<button','<button form="other"'),
                      privacy.replace('>Close<',' aria-label="Close">Accept all<'),
                      '<div role="dialog">Other dialog</div>'+privacy]) {
      set(html)
      const before=clicks.length
      check(!see().cookies,'Ambiguous, unauthorized or downstream cookie operation')
      no('cookies')
      check(clicks.length===before,'Cookie action changed the page')
    }
    for(const challenge of ['Verify you are human','Are you a robot?', 'Access denied', 'Too many requests',
                             'Sign in to continue', '<input type="password">','<input autocomplete="one-time-code">',
                             '<iframe src="about:blank#captcha"></iframe>']){
      set(challenge+privacy)
      const before=clicks.length
      check(see().state==='blocked'&&!see().cookies,'Challenge plus cookie notice')
      no('cookies')
      check(clicks.length===before,'Challenge was dismissed')
    }
    set('Please verify you are human')
    check(see().state==='blocked','Verification challenge')
    set('Pay now')
    check(see().state==='blocked','Payment screen')

    const address='https://www.etihad.com/en-us/flights/flights-from-new-york-to-bangkok'
    const form=makeForm(new URL(address))
    const trip={start:'2027-03-09',end:'2027-03-16'}
    const step=(html,state,id,request=trip)=>{
      set(html)
      clicks.length=0
      const response=form(request)
      check(response.state===state && (id?clicks.length===1&&clicks[0]===id:!clicks.length),
        'Form expected '+state+' '+(id||'')+', got '+response.state+' '+(response.reason||''))
    }
    const from='<button aria-label="Clear From New York, JFK, John F Kennedy Airport, United States of America filter">close</button>'
    const route='<button aria-label="fc-booking-journey-type-aria-label, Round-trip">Round-trip</button>'+
      '<button aria-label="fc-booking-passengers-button-description, 1 Passenger, Economy">1 Passenger, Economy</button>'+
      from+'<button aria-label="Clear To Bangkok, BKK, Suvarnabhumi Airport, Thailand filter">close</button>'
    const panel=(first,second,calendar='')=>route+'<button id="start">'+first+'</button>'+calendar+
      '<button id="end">'+second+'</button><button id="search">Search Flights</button>'+from
    const calendar=days=>'<div role="dialog">Travel dates <button id="prev" aria-label="fc-booking-date-selector-previous-month">Prev</button>'+
      '<button id="next" aria-label="fc-booking-date-selector-next-month">Next</button>'+
      days.map(d=>'<button id="day'+Number(d.slice(0,2))+'" role="gridcell" aria-label="'+d+', , ">'+Number(d.slice(0,2))+'</button>').join('')+
      '<button id="done">Done</button></div>'
    const start='09 Mar 27',end='16 Mar 27',march=calendar([start,end])
    const closed=panel(start,end)
    step('','loading')
    check(makeForm(new URL(address+'-other'))(trip).state==='blocked','Unexpected marketing path')
    check(makeForm(new URL(address.replace('www','other')))(trip).state==='blocked','Unexpected marketing domain')
    step(closed,'blocked',null,{start:trip.end,end:trip.start})
    step(closed,'blocked',null,{start:'2027-02-29',end:trip.end})
    step(closed.replace('JFK','EWR'),'blocked')
    step(closed.replace('BKK','DMK'),'blocked')
    step(closed.replace('1 Passenger','2 Passengers'),'blocked')
    step(closed.replaceAll('Round-trip','One-way'),'blocked')
    step(closed+'<div role="dialog">Cookie settings <button id="dismiss">Close</button></div>','acted','dismiss')
    step(panel('07 Jan 27','14 Jan 27'),'acted','start')
    step(panel('07 Jan 27','14 Jan 27',calendar(['01 Jan 27','28 Feb 27'])),'acted','next')
    step(panel('07 Apr 27','14 Apr 27',calendar(['01 Apr 27','30 Apr 27'])),'acted','prev')
    step(panel('07 Jan 27','14 Jan 27',march),'acted','day9')
    step(panel(start,'DD MMM YY',march),'acted','day16')
    step(panel(start,'DD MMM YY'),'acted','end')
    step(panel(start,end,march),'acted','done')
    step(panel(start,'DD MMM YY',calendar([start,end,end])),'blocked')
    step(panel(start,'DD MMM YY',march.replace('id="day16"','id="day16" disabled')),'blocked')
    step(closed.replace('id="search"','id="search" disabled'),'loading')
    step(closed.replace('id="search"','id="search" formaction="https://example.org/"'),'blocked')
    step('<form action="https://example.org/">'+closed+'</form>','blocked')
    step(closed+'<button>Search Flights</button>','loading')
    step(closed+'Verify you are human','blocked')
    step(closed+'Please confirm that you are a real user.','blocked')
    check(see().state==='blocked','Real user verification challenge')
    step(closed,'submitted','search')
    document.body.textContent='PASS '+count+' flight adapter tests'
  }catch(e){document.body.textContent='FAIL '+e.message}
}
const root=mkdtempSync(join(tmpdir(),'forge-etihad-test-'))
try {
  const page=join(root,'fixture.html')
  writeFileSync(page,'<!doctype html><meta charset="UTF-8"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'"><main></main>'+
    '<script>('+fixture.toString()+')((location)=>(\n'+reader+'\n),(location)=>(\n'+formReader+'\n))</script>')
  const test=spawnSync(chrome,['--headless','--disable-background-networking','--disable-extensions','--no-first-run','--no-default-browser-check','--user-data-dir='+join(root,'profile'),'--dump-dom',pathToFileURL(page).href],{encoding:'utf8',timeout:30000})
  assert.equal(test.status,0,String(test.error||test.stderr).slice(-470))
  const result=test.stdout.match(/<body>([^<]{1,250})<\/body>/)?.[1]
  assert.match(result||'Fixture failed to run',/^PASS \d+ flight adapter tests$/)
  console.log(result)
} finally {rmSync(root,{recursive:true,force:true,maxRetries:3})}
