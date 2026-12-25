'use strict'

// This panel has no microphone or model-execution controls. It operates only
// the speech installation and choice RPCs. The composer owns recording.
window.openVoiceSettings = async function openVoiceSettings(){
  show('Voice input',
    '<section id="voiceSettings">'+
      '<p class="help">Press ⇧⌘D to start or finish dictation. Review the text before sending. Both recognizers run on your Mac.</p>'+
      '<div class="bonsaiIntro" style="margin-top:18px">'+icon('mic')+
        '<div><b>Moonshine Medium</b><p>English · Included · macOS 15+</p></div>'+
        '<span class="spacer"></span><button id="speechMoonshine" class="outline" disabled>Use</button></div>'+
      '<div class="bonsaiIntro" style="margin-top:10px">'+icon('cpu')+
        '<div><b>Parakeet TDT v3</b><p>NVIDIA · 25 languages · INT8</p></div>'+
        '<span class="spacer"></span><button id="speechParakeet" class="outline" disabled>Use</button></div>'+
      '<p id="speechPack" class="help" style="margin:12px 0 0"></p>'+
      '<div class="status" id="speechStatus" aria-live="polite" role="status">Checking recognizers…</div>'+
      '<div class="actions"><button id="speechBack" class="outline">Abilities</button>'+
        '<div class="spacer"></div><button id="speechCancel" class="outline" hidden>Cancel download</button>'+
        '<button id="speechDownload" class="primary" disabled>Download Parakeet</button>'+
      '</div></section>')
  const pane=$('#voiceSettings')
  const q=id=>pane.querySelector('#speech'+id)
  const alive=()=>modal.open&&pane.isConnected
  let timer,nonce=0,downloadPending=false
  const tell=(text,bad=false)=>{
    q('Status').textContent=text
    q('Status').classList.toggle('error',bad)
  }
  function paint(state){
    const {engine,installed,installing,available,progress}=state
    q('Moonshine').textContent=engine==='moonshine'?'Selected':'Use'
    q('Parakeet').textContent=engine==='parakeet'?'Selected':'Use'
    q('Moonshine').disabled=engine==='moonshine'||installing
    q('Parakeet').disabled=!installed||engine==='parakeet'||installing
    q('Download').hidden=installing
    q('Download').textContent=installed?'Repair Parakeet':'Download Parakeet'
    q('Download').className=installed?'outline':'primary'
    q('Download').disabled=!available||installing
    q('Cancel').hidden=!installing
    q('Cancel').disabled=false
    q('Pack').textContent=!available&&!installed?
      'Parakeet needs an Apple silicon Mac and Python 3 from Apple’s developer tools.':
      installed?'Parakeet is installed in Application Support. Repair downloads a verified copy.':
      'Optional download of about 685 MB from PyPI and Hugging Face. Allow 1 GB free for the private recognizer and language model.'
    tell(installing?progress:engine==='parakeet'?'Using Parakeet v3.':
      installed?'Using Moonshine. Parakeet is ready to select.':'Using Moonshine.')
  }
  async function refresh(){
    const turn=++nonce
    clearTimeout(timer)
    try{
      if(!alive())return
      const state=await rpc('speechStatus')
      if(!alive()||turn!==nonce)return
      if(downloadPending&&!state.installing){
        timer=setTimeout(refresh,800)
        return
      }
      paint(state)
      if(state.installing)timer=setTimeout(refresh,800)
    }catch(e){if(alive()&&turn===nonce)tell(e.message||String(e),true)}
  }
  async function act(action,data){
    clearTimeout(timer)
    nonce++
    for(const button of pane.querySelectorAll('button:not(#speechBack)'))button.disabled=true
    if(action==='speechInstall'){
      downloadPending=true
      tell('Waiting for download approval…')
      timer=setTimeout(refresh,800)
    }
    try{
      const state=await rpc(action,data||{})
      if(action==='speechInstall')downloadPending=false
      if(!alive())return
      clearTimeout(timer)
      nonce++
      paint(state)
      if(state.installing)timer=setTimeout(refresh,800)
    }catch(e){
      if(action==='speechInstall')downloadPending=false
      if(!alive())return
      await refresh()
      if(alive())tell(e.message||String(e),true)
    }
  }
  q('Moonshine').onclick=()=>act('speechSelect',{engine:'moonshine'})
  q('Parakeet').onclick=()=>act('speechSelect',{engine:'parakeet'})
  q('Download').onclick=()=>act('speechInstall')
  q('Cancel').onclick=()=>act('speechInstallCancel')
  q('Back').onclick=()=>{
    clearTimeout(timer)
    if(typeof window.openAbilities==='function')window.openAbilities()
    else modal.close()
  }
  modal.addEventListener('close',()=>clearTimeout(timer),{once:true})
  await refresh()
}
