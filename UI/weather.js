'use strict'

// All traffic goes through the native, fixed-host service. Only the city
// selection is saved. A forecast never enters the prompt or conversation.
const ForgeWeather=(()=>{
  const refreshMS=30*60*1000, retryMS=5*60*1000, expiryMS=90*60*1000
  const effects=['rain','wind','winter','weather']
  const coord=(n,max)=>Number.isFinite(n)&&Math.abs(n)<=max
  const key=p=>p ? p.latitude+'/'+p.longitude : ''
  function place(p){
    if(!p||typeof p.name!=='string'||!p.name.trim()||p.name.length>320||
       !coord(p.latitude,90)||!coord(p.longitude,180))return null
    return {name:p.name.trim(),latitude:Math.round(p.latitude*100)/100,longitude:Math.round(p.longitude*100)/100}
  }
  function conditions(value,now=Date.now()){
    if(!value)return null
    const {code,wind,gust,precipitation,snowfall,temperature,time}=value
    if(![code,wind,gust,precipitation,snowfall,temperature,time].every(Number.isFinite)||
       !Number.isInteger(code)||code<0||code>99||Math.min(wind,gust,precipitation,snowfall)<0||
       time*1000>now+20*60*1000||now-time*1000>=expiryMS)return null
    // Snow and liquid precipitation take precedence over a windy reading.
    const snow=snowfall>0||[71,73,75,77,85,86].includes(code)
    const rain=precipitation>0||(code>=51&&code<=67)||(code>=80&&code<=82)||code>=95
    const windy=wind>=20||gust>=35
    const scene=snow?'winter':rain?'rain':windy?'wind':'clear'
    const label=snow?'Snow':rain?'Rain':windy?'Wind':code>=2?'Cloudy':'Calm'
    const strength=Math.min(1,scene==='rain'?precipitation/2:scene==='winter'?snowfall/0.6:wind/45)
    const clock=new Date(time*1000).toLocaleTimeString([],{hour:'numeric',minute:'2-digit'})
    return {scene,strength,breeze:Math.min(1,wind/45),expires:time*1000+expiryMS,
      text:label+' · '+Math.round(temperature)+' °C · '+Math.round(wind)+' km/h · '+clock}
  }
  function markup(){
    return '<label id="weatherBackdropRow" hidden><input id="weatherBackdrop" type="checkbox"> Show weather in the background</label>'+
      '<section id="weatherOptions" hidden aria-label="Local weather">'+
        '<label for="weatherSearch">City or town</label>'+
        '<div class="weatherQuery"><input class="field" id="weatherSearch" type="search" maxlength="80" autocomplete="off" placeholder="Search by name" aria-describedby="weatherPrivacy">'+
        '<button type="button" class="outline" id="weatherFind">Find city</button></div>'+
        '<div id="weatherMatches" hidden><label for="weatherPlaces">Weather location</label>'+
        '<select class="field" id="weatherPlaces" aria-describedby="weatherStatus"></select></div>'+
        '<div id="weatherStatus" class="help" role="status" aria-atomic="true"></div>'+
        '<p class="help" id="weatherPrivacy">Find city sends the search text to Open-Meteo. Choosing a city sends rounded coordinates for a preview. Save to refresh every 30 minutes while using Forge. No device location is needed.</p>'+
        '<div class="weatherCredit help">Weather by <button type="button" data-credit="forecast">Open-Meteo</button> · Places by <button type="button" data-credit="cities">GeoNames</button></div>'+
      '</section>'
  }

  function create(rpc,available,changed){
    let enabled=null,active=null,alarm=0,cache=null,next=0,previewing=false
    function cancel(){
      if(!active)return
      active=null
      rpc('weatherCancel',{}).catch(()=>{})
    }
    function clear(){
      clearTimeout(alarm);alarm=0
    }
    function reading(city=enabled){
      return city&&key(city)===cache?.key&&cache.value.expires>Date.now()?cache.value:null
    }
    async function request(op,params,receive){
      const id={}
      active=id
      let response
      try{response=await rpc(op,params)}catch{response=null}
      if(active!==id)return
      active=null
      receive(response)
    }
    function forecast(city,receive){
      const {latitude,longitude}=city
      request('weatherCurrent',{latitude,longitude},value=>receive(conditions(value)))
    }
    function sync(){
      clear()
      if(previewing||!enabled)return
      if(!available()){cancel();return}
      if(cache&&!reading()){cache=null;changed()}
      if(active)return
      const now=Date.now()
      if(next>now){
        const due=cache?Math.min(next,cache.value.expires):next
        alarm=setTimeout(sync,Math.max(250,due-now))
        return
      }
      const city=enabled
      forecast(city,value=>{
        if(value)cache={key:key(city),value}
        next=Date.now()+(value?refreshMS:retryMS)
        changed();sync()
      })
    }
    function apply(prefs){
      const city=prefs.season==='weather'?place(prefs.weatherPlace):null
      if(!city||key(city)!==key(enabled)){
        clear();cancel()
        if(key(city)!==cache?.key)cache=null
        next=cache?Date.now()+refreshMS:0
      }
      enabled=city
      sync()
    }
    function edit(modal,prefs,refresh){
      previewing=true
      clear();cancel()
      const get=id=>modal.querySelector('#'+id)
      const menu=get('seasonChoice'),options=get('weatherOptions'),search=get('weatherSearch')
      const find=get('weatherFind'),matches=get('weatherMatches'),list=get('weatherPlaces')
      const label=get('weatherStatus'),backdrop=get('weatherBackdrop')
      let chosen=place(prefs.weatherPlace),sample=reading(chosen),places=[],loading=false
      backdrop.checked=prefs.weatherBackdrop!==false
      const status=(text,warn=false)=>{
        label.textContent=text
        label.classList.toggle('weatherWarning',warn)
      }
      const display=()=>{
        if(sample)status(sample.text+(sample.scene==='clear'?' · Soft light':''))
        else if(chosen)status('Weather unavailable. The background stays plain until a refresh succeeds.',true)
        else status('Choose a city to preview the local conditions.')
      }
      const populate=items=>{
        places=items
        list.replaceChildren(new Option('Choose a city…',''))
        for(const [i,p] of items.entries())list.add(new Option(p.name,String(i)))
        matches.hidden=items.length===0
      }
      if(chosen){populate([chosen]);list.value='0'}
      const preview=()=>{
        cancel()
        sample=reading(chosen)
        if(!chosen||sample){display();refresh();return}
        status('Checking the weather…')
        refresh()
        forecast(chosen,value=>{
          sample=value
          display();refresh()
        })
      }
      const update=()=>{
        const weather=menu.value==='weather'
        get('weatherBackdropRow').hidden=!effects.includes(menu.value)
        options.hidden=!weather
        if(!weather){cancel();find.disabled=false;loading=false}
        else if(chosen&&!sample)preview()
        else display()
        refresh()
      }
      function lookup(){
        const query=search.value.trim()
        if(menu.value!=='weather'||loading)return
        if(query.length<2){status('Enter at least two characters.',true);search.focus();return}
        cancel()
        find.disabled=loading=true
        chosen=sample=null
        populate([])
        status('Looking for matching cities…')
        refresh()
        request('weatherSearch',{query},rows=>{
          find.disabled=false;loading=false
          if(!Array.isArray(rows)){status('Search unavailable. Check the connection and try again.',true);return}
          populate(rows.map(place).filter(Boolean).slice(0,8))
          if(!places.length){status('No matches. Try a nearby town or a different spelling.',true);return}
          status('Choose a city to preview conditions.')
          list.focus()
        })
      }
      find.addEventListener('click',lookup)
      search.addEventListener('keydown',e=>{
        if(e.key==='Enter'&&!e.isComposing){e.preventDefault();lookup()}
      })
      list.addEventListener('change',()=>{
        chosen=list.value===''?null:places[Number(list.value)]||null
        preview()
      })
      for(const button of options.querySelectorAll('[data-credit]')){
        button.addEventListener('click',()=>rpc('weatherCredit',{source:button.dataset.credit})
          .catch(()=>status('Could not open the source website.',true)))
      }
      modal.addEventListener('close',()=>{
        cancel();previewing=false
        sync()
      },{once:true})
      menu.addEventListener('change',update)
      return {
        update,
        sample:()=>sample,
        collect(){
          const weather=menu.value==='weather'
          if(weather&&!chosen){
            status('Select a city before saving, or choose another decoration.',true)
            const target=matches.hidden?search:list
            target.focus()
            return null
          }
          if(weather&&sample)cache={key:key(chosen),value:sample}
          if(weather)next=sample?Date.now()+refreshMS:0
          return {weatherPlace:weather?chosen:null,weatherBackdrop:backdrop.checked}
        }
      }
    }
    return {apply,reading,sync,edit}
  }
  return {conditions,place,markup,create,effects}
})()
