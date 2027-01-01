'use strict'

// Calendar, manual themes and optional city weather share one motion clock.
// Neither the prompt nor any of its characters are passed to a renderer.
const ForgeSeasons=(()=>{
  const art={winter:forgeWinter,spring:forgeSpring,summer:forgeSummer,autumn:forgeAutumn,rain:ForgeWeatherArt.rain,wind:ForgeWeatherArt.wind,clear:ForgeWeatherArt.clear}
  const names={weather:'Local weather',rain:'Rain',wind:'Wind',winter:'Winter · Snowfall',spring:'Spring',summer:'Summer',autumn:'Autumn',off:'Off'}
  const choice=value=>Object.hasOwn(names,value)||value==='south'?value:'auto'
  function resolve(value,date=new Date()){
    const id=choice(value)
    if(id!=='auto'&&id!=='south')return id
    const m=(date.getMonth()+(id==='south'?7:1))%12
    return ['winter','spring','summer','autumn'][Math.floor(m/3)]
  }
  function drawing(canvas,season,theme,w,h,weather={}){
    const ctx=canvas.getContext('2d')
    if(!ctx||!Object.hasOwn(art,season))return null
    const scale=Math.min(2,window.devicePixelRatio||1)
    canvas.width=Math.round(w*scale);canvas.height=Math.round((h+14)*scale)
    ctx.setTransform(canvas.width/w,0,0,canvas.height/(h+14),0,0)
    let seed=84013
    const random=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
    const paint=art[season]({w,h,theme,random,...weather})
    // Clip the part of the artwork below the lip to the rounded field.
    const path=new Path2D()
    path.rect(0,0,w,h)
    path.roundRect(0,h,w,44,19)
    ctx.clip(path)
    return (t,pulse=0,at=w/2)=>{
      ctx.clearRect(0,0,w,h+14)
      paint(ctx,t,pulse,at)
    }
  }
  function markup(prefs){
    const items={auto:'Automatic · North ('+names[resolve('auto')]+')',south:'Automatic · South ('+names[resolve('south')]+')',...names}
    const selected=choice(prefs.season)
    return '<div class="seasonHeading"><label for="seasonChoice">Prompt decoration</label>'+
      '<label><input type="checkbox" id="seasonMotion" '+(prefs.seasonMotion!==false?'checked':'')+'> Animate</label></div>'+
      '<div id="seasonSample" aria-hidden="true"><canvas></canvas></div>'+
      '<select id="seasonChoice" class="field" aria-describedby="seasonNote">'+Object.entries(items).map(([key,title])=>
        '<option value="'+key+'" '+(selected===key?'selected':'')+'>'+title+'</option>').join('')+'</select>'+
      '<p class="help" id="seasonNote"></p>'+ForgeWeather.markup()
  }
  function mount(rpc){
    const rim=document.getElementById('seasonRim'),canvas=rim.querySelector('canvas')
    const composer=document.getElementById('composer'),modal=document.getElementById('modal')
    const input=document.getElementById('input'),reduced=matchMedia('(prefers-reduced-motion: reduce)')
    const sky=document.getElementById('weatherSky'),main=document.getElementById('main')
    const weather=ForgeWeather.create(rpc,()=>!document.hidden&&document.hasFocus()&&!busy&&!modal.open,()=>update(true))
    let editor=null,backdrop=true,paintSky=null,skyKey=''
    let current='off',mode='off',theme='',motion=true,busy=false,visible=true
    let width=0,height=0,draw=null,timer=0,rollover=0,time=0,last=0,until=0,burst=-1000,at=0
    function stop(){
      clearTimeout(timer);timer=0;last=0
    }
    function canMove(){
      return draw&&motion&&theme!=='contrast'&&!busy&&!reduced.matches&&visible&&!document.hidden&&document.hasFocus()&&!modal.open
    }
    function skyLayout(force=false){
      if(!sky||!main)return
      const w=main.clientWidth,h=main.clientHeight,empty=main.classList.contains('empty')
      const allowed=draw&&backdrop&&theme!=='contrast'&&ForgeWeather.effects.includes(mode)&&
        ['winter','rain','wind'].includes(current)&&w>=96&&h>=96&&(empty||w>808)
      const heading=empty?main.querySelector('h1')?.getBoundingClientRect():null
      const y=heading?Math.round(heading.top-main.getBoundingClientRect().top):0
      const signature=allowed?[w,h,empty,y,heading?.height].join('/'):'off'
      if(!force&&skyKey===signature)return
      skyKey=signature
      sky.hidden=!allowed
      paintSky=null
      if(!allowed){sky.width=sky.height=0;return}
      let seed=44031
      const random=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
      const quiet=heading?[w/2-281,y-8,562,heading.height+16]:[w/2-385,0,770,h]
      paintSky=ForgeWeatherArt.sky(sky,{w,h,theme,scene:current,random,quiet,...weather.reading()})
      paintSky?.(time)
    }
    function tick(){
      timer=0
      const now=performance.now()
      if(!canMove()||now>until){last=0;return}
      time+=last?Math.min(0.1,(now-last)/1000):.05
      last=now
      draw(time,Math.max(0,1-(now-burst)/900),at)
      paintSky?.(time)
      timer=setTimeout(tick,50)
    }
    function wake(){
      if(!canMove()){stop();return}
      until=performance.now()+(paintSky?32000:12000)
      if(!timer)tick()
    }
    function pulse(x){
      if(!canMove())return
      at=Math.max(18,Math.min(width-18,x))
      burst=performance.now();wake()
    }
    function layout(force=false){
      const w=rim.clientWidth,h=rim.clientHeight
      if(!force&&w===width&&h===height){skyLayout();return}
      width=w;height=h
      stop();draw=null;burst=-1000
      if(!w||!h||w<96||rim.hidden||current==='off'){
        canvas.width=canvas.height=0
        skyLayout(true)
        return
      }
      draw=drawing(canvas,current,theme,w,h,weather.reading())
      skyLayout(true)
      draw?.(current==='winter'&&(!motion||theme==='contrast'||reduced.matches)?22:time);wake()
    }
    function update(force=false){
      clearTimeout(rollover)
      const season=mode==='weather'?(weather.reading()?.scene||'off'):resolve(mode)
      if(mode==='auto'||mode==='south'){
        const now=new Date()
        rollover=setTimeout(update,Math.max(1000,new Date(now.getFullYear(),now.getMonth(),now.getDate()+1)-now+100))
      }
      if(force||current!==season){
        if(current!==season)time=0
        current=season
        rim.hidden=season==='off'
        rim.dataset.season=season
        layout(true)
      }
    }
    function apply(prefs,nextTheme){
      mode=choice(prefs.season);theme=nextTheme;motion=prefs.seasonMotion!==false
      backdrop=prefs.weatherBackdrop!==false
      weather.apply(prefs)
      update(true)
    }
    function setBusy(value){
      if(value===busy)return
      busy=value
      weather.sync()
      if(busy)stop();else wake()
    }
    const size=new ResizeObserver(()=>layout())
    size.observe(rim)
    if(main&&sky){
      // First paint changes the padding inside the main pane.
      size.observe(main,{box:'border-box'})
      size.observe(composer,{box:'border-box'})
      size.observe(main.querySelector('h1'),{box:'border-box'})
      new MutationObserver(()=>skyLayout()).observe(main,{attributes:true,attributeFilter:['class']})
    }
    const viewport=new IntersectionObserver(([entry])=>{
      visible=entry.isIntersecting
      if(!visible)stop();else wake()
    })
    viewport.observe(rim)
    const dialog=new MutationObserver(()=>{weather.sync();wake()})
    dialog.observe(modal,{attributes:true,attributeFilter:['open']})
    input.addEventListener('input',()=>pulse(width*(.09+Math.random()*.82)))
    composer.addEventListener('pointerdown',event=>pulse(event.clientX-composer.getBoundingClientRect().left))
    composer.addEventListener('pointerenter',wake)
    composer.addEventListener('focusin',wake)
    window.addEventListener('focus',()=>{weather.sync();update();layout();wake()})
    window.addEventListener('blur',()=>{stop();weather.sync()})
    document.addEventListener('visibilitychange',()=>{
      weather.sync()
      if(document.hidden)stop()
      else {update();layout();wake()}
    })
    reduced.addEventListener('change',()=>layout(true))
    function preview(prefs){
      const sample=modal.querySelector('#seasonSample'),select=modal.querySelector('#seasonChoice')
      const note=modal.querySelector('#seasonNote'),toggle=modal.querySelector('#seasonMotion')
      const picker=modal.querySelector('#appearance')
      const refresh=()=>{
        const data=select.value==='weather'?editor?.sample():null
        const name=select.value==='weather'?data?.scene:resolve(select.value)
        sample.hidden=!name||name==='off'
        toggle.disabled=name==='off'
        const still=picker.value==='contrast'||reduced.matches
        const hasCity=!!prefs.weatherPlace&&select.value!=='weather'
        note.textContent=(toggle.disabled?'The prompt box stays plain.':
          still?'Reduce Motion and High contrast keep the artwork still.':
          select.value==='weather'?'Local weather replaces the seasonal decoration.':
          select.value==='auto'||select.value==='south'?'Automatic follows the selected hemisphere.':
          toggle.checked?'Motion pauses while idle and during a run.':'Still artwork only.')+
          (hasCity?' Saving this choice removes your weather location.':'')
        if(!sample.hidden&&sample.clientWidth>96){
          const paint=drawing(sample.querySelector('canvas'),name,picker.value,sample.clientWidth,sample.clientHeight,data)
          paint?.(name==='winter'?22:1)
        }
      }
      editor=weather.edit(modal,prefs,refresh)
      picker.addEventListener('change',refresh)
      toggle.addEventListener('change',refresh)
      editor.update()
      const observer=new ResizeObserver(refresh)
      observer.observe(sample)
      modal.addEventListener('close',()=>{observer.disconnect();editor=null},{once:true})
    }
    function collect(){
      const config=editor?.collect()
      return config?{season:choice(modal.querySelector('#seasonChoice').value),
        seasonMotion:modal.querySelector('#seasonMotion').checked,...config}:null
    }
    return {apply,setBusy,preview,collect}
  }
  return {resolve,markup,mount,drawing}
})()
