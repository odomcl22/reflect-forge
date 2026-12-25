'use strict'

// Only text crosses into the composer. The host owns mic permission, audio,
// the length limit and recognition. Each new attempt has its own identity.
function makeDictation(request) {
  const composer=$('#composer'), bar=$('#voiceBar'), toolbar=$('.composeBar')
  const state=$('#voiceState'), elapsed=$('#voiceTime')
  const done=$('#voiceFinish'), cancelButton=$('#voiceCancel')
  const canvas=$('#voiceWave'), pen=canvas.getContext('2d')
  const placeholder=input.placeholder
  const history=new Float32Array(128)
  let phase='', attempt=null, timer, started, peak=0

  function tick(){
    const seconds=Math.floor((performance.now()-started)/1000)
    elapsed.textContent=Math.floor(seconds/60)+':'+String(seconds%60).padStart(2,'0')
    history.copyWithin(0,1)
    history[history.length-1]=peak
    peak=0
    const width=canvas.clientWidth
    if(!width)return
    const n=Math.min(history.length,Math.floor(width/5))
    pen.setTransform(canvas.width/width,0,0,canvas.height/34,0,0)
    pen.clearRect(0,0,width,34)
    pen.lineWidth=2.6;pen.lineCap='round';pen.strokeStyle='#97ebcd'
    for(let i=0;i<n;i++){
      const level=history[history.length-n+i], h=level*13
      const x=width-3-(n-1-i)*5
      pen.globalAlpha=(level>0.015?1:0.32)*Math.min(1,(i+2)/12)
      pen.beginPath();pen.moveTo(x,17-h);pen.lineTo(x,17+h+.15);pen.stroke()
    }
  }

  function paint(next){
    phase=next
    clearInterval(timer)
    bar.hidden=!phase
    toolbar.hidden=!!phase
    composer.dataset.voice=phase
    input.readOnly=!!phase
    input.placeholder=phase?'Your words will appear here for review.':placeholder
    const listening=phase==='listening'
    done.hidden=!listening
    elapsed.hidden=!listening
    cancelButton.disabled=phase==='stopping'
    state.textContent={opening:'Starting microphone…',listening:'Listening',transcribing:'Transcribing on this Mac…',stopping:'Cancelling…'}[phase]||''
    if(listening){
      history.fill(0)
      peak=0
      started=performance.now()
      tick()
      timer=setInterval(tick,80)
      done.focus()
    }
  }

  function reset(){
    attempt=null
    paint('')
    input.focus()
  }

  function failure(error) {
    const message=String(error?.message||error||'Unable to start dictation.').trim()
    const permission=/denied|privacy|mic.*(permission|access)|access.*mic/i.test(message)
    const setup=/Setup Voice|missing.*model|voice.*install/i.test(message)
    const silence=/no speech|silence|no audio|didn.t hear|nothing to transcribe/i.test(message)
    const title=permission?'Allow microphone access':setup?'Set up on-device dictation':silence?'No speech detected':'Dictation unavailable'
    let help=message
    if(permission&&!message.includes('Privacy'))help+=' Open System Settings → Privacy & Security → Microphone and turn on Reflect Forge.'
    if(setup&&!message.includes('Setup Voice'))help+=' Run Setup Voice.command in the Reflect Forge folder and try again.'
    reset()
    show(title,'<p class="help selectable voiceHelp">'+esc(help)+'</p><div class="actions">'+btn('close','','OK','primary')+'</div>')
    modal.addEventListener('close',()=>input.focus(),{once:true})
  }

  async function start(){
    if(phase)return
    const current=attempt={draft:input.value,cursor:input.selectionEnd}
    paint('opening')
    try{
      await request('dictateStart')
      if(attempt===current)paint('listening')
    }catch(e){if(attempt===current)failure(e)}
  }

  async function finish(){
    if(phase!=='listening')return
    const current=attempt
    paint('transcribing')
    try{
      const response=await request('dictateFinish')
      if(attempt!==current)return
      const text=typeof response==='string'?response.trim():''
      if(!text)throw Error('No speech detected. Check your microphone and try again.')
      // A browser excerpt may have arrived while recognition was running.
      // Never drop that text, the previous selection, or an existing attachment.
      const at=input.value===current.draft?current.cursor:input.value.length
      const insertion=dictationText(input.value,at,text)
      reset()
      input.setSelectionRange(at,at)
      // Prefer the browser's own undo stack, with a plain-text fallback.
      const before=input.value
      try{document.execCommand?.('insertText',false,insertion)}catch{}
      if(input.value===before)input.setRangeText(insertion,at,at,'end')
      resizeInput()
      closePop()
    }catch(e){if(attempt===current)failure(e)}
  }

  async function cancel(){
    if(!phase||phase==='stopping')return
    attempt=null
    paint('stopping')
    try{await request('dictateCancel');reset()}
    catch(e){failure(e)}
  }

  return {start,finish,cancel,limit:finish,
    level(value){if(phase==='listening'&&Number.isFinite(value))peak=Math.max(peak,Math.min(1,value))},
    get busy(){return !!phase}
  }
}

function dictationText(value,at,text){
  const left=value.slice(0,at), right=value.slice(at)
  // Keep whitespace, punctuation and Asian scripts adjacent where appropriate.
  const noSpace=/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]/u
  const prefix=left&&!/[\s([{/—]$/.test(left)&&!/^[,.;:!?)}\]]/.test(text)&&!noSpace.test(left.slice(-1)+text[0])?' ':''
  const suffix=right&&!/^[\s,.;:!?)}\]/]/.test(right)&&!noSpace.test(text.slice(-1)+right[0])?' ':''
  return prefix+text+suffix
}
