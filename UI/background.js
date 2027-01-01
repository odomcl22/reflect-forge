'use strict'
// The running task owns its session, provider, approvals and native tools
// until it settles. Secondary drafts have separate composers. Only text and
// its destination are saved. Closing Forge expires permission to send.
const ForgeBackground=(()=>{
  const queue=[]
  let pumping=false,previewHidden=false
  const projectKey=()=>JSON.stringify([project?.path||'',project?.rootID||''])
  // Limit routing metadata to the same identifiers saved by the model picker.
  // A secret, automatic tool grant or executable action never enters this record.
  const modelKey=c=>JSON.stringify([c?.kind,c?.model,c?.endpoint,c?.file,c?.adapter].map(v=>typeof v==='string'?v:''))
  const reviews=()=>sessions.filter(s=>typeof s.reviewChat?.text==='string'&&s.reviewChat.text.trim())
  function enqueue(job){
    // The original message already lives in composer or followUpDraft. Until
    // restart, permission to run exists only in the in-memory queue.
    job.target.queuedChat={v:1,client:modelKey(job.client),model:job.client?.model||'',
      folder:job.folder,follow:!!job.follow}
    if(job.follow)queue.unshift(job)
    else queue.push(job)
  }
  const available=()=>!!active?.clock&&!active.live&&!active.manual
  const matches=job=>config===job.client&&projectKey()===job.folder&&sessions.includes(job.target)&&
    !ProjectMemory.missing()&&!ProjectMemory.busy()&&!needsModel()
  function preview(){
    const hide=!!active?.fare&&modal.open
    if(hide===previewHidden)return
    previewHidden=hide
    rpc('hideResearchPreview',{hidden:hide}).catch(error)
  }
  function sync(){
    const button=$('#queuedChats')
    const count=reviews().length
    button.hidden=!queue.length&&!count
    button.textContent=[queue.length?queue.length+' queued':'',count?count+' to review':''].filter(Boolean).join(' · ')
    button.setAttribute('aria-label',count?'Review '+count+' unsent '+(count===1?'draft':'drafts')+(queue.length?' and '+queue.length+' queued':''):button.textContent)
    const notice=$('#taskNotice')
    if(notice){
      notice.textContent=!active?'Work finished · Return to chat':approval||active.question?'Needs your input · Return to chat':'Running · '+(status||'Working')+' · Return to chat'
      notice.classList.toggle('needsReview',!!(approval||active?.question))
    }
    if($('#sendLater'))$('#sendLater').textContent=active?'Queue chat':'Send chat'
    preview()
    if(!active&&queue.length&&!pumping&&!modal.open)queueMicrotask(pump)
  }
  function notice(){
    if(modal.open&&available()&&!$('#taskNotice')){
      const button=document.createElement('button')
      button.id='taskNotice';button.type='button';button.onclick=()=>modal.close()
      modal.querySelector('.heading')?.after(button)
    }
    sync()
  }
  function showHistory(target){
    if(!target)return
    if(target===session){modal.close();return}
    const chat=target.events.filter(e=>e.type==='user'||e.type==='assistant'||e.type==='guidance')
    show('Conversation','<div class="bgReading"><h3>'+esc(target.title)+'</h3>'+
      chat.map(e=>'<section><b>'+esc(e.type==='assistant'?'Reflect Forge':'You')+'</b><p class="selectable">'+esc(e.text)+'</p></section>').join('')+
      (target.composer?.text?'<section><b>Draft</b><p class="selectable">'+esc(target.composer.text)+'</p></section>':'')+'</div>'+
      '<div class="actions">'+btn('close','','Done')+'</div>')
    notice()
  }
  function draftChat(){
    if(queue.length>=6)return showQueue()
    const client=config,folder=projectKey()
    let target
    show('New chat','<div class="bgCompose"><label for="nextPrompt">Message</label>'+
      '<textarea id="nextPrompt" class="field" rows="6" maxlength="'+prefs.budget+'" placeholder="Write a separate question…"></textarea>'+
      '<p class="help">'+esc(client?.model)+' · Chat only. The current task keeps running. Queued chats run one at a time. Closing this window saves your draft.</p>'+
      '<div class="actions">'+btn('close','','Close')+'<button class="primary" id="sendLater" disabled>Queue chat</button></div></div>')
    const field=$('#nextPrompt'),submit=$('#sendLater')
    function edit(){
      const text=field.value.trim()
      submit.disabled=!text
      if(!target&&text){
        target={id:id(),title:'New chat',path:project?.path||'',mode:'Chat',events:[]}
        if(project?.rootID)target.rootID=project.rootID
        sessions.unshift(target)
      }
      if(!target)return
      if(text){
        if(!sessions.includes(target))sessions.unshift(target)
        target.title=text.slice(0,54).replace(/\s+/g,' ')
        target.composer={text:field.value,files:[]}
      }else sessions=sessions.filter(s=>s!==target)
      ProjectMemory.edited()
    }
    field.oninput=edit
    field.onkeydown=e=>{
      if(e.key==='Enter'&&!e.shiftKey&&!e.isComposing&&!e.repeat){e.preventDefault();submit.click()}
    }
    submit.onclick=()=>{
      if(!target||!field.value.trim()||submit.disabled)return
      submit.disabled=true
      enqueue({target,client,folder,text:field.value.trim()})
      modal.close()
      save();nav()
    }
    modal.addEventListener('close',()=>{save();nav()},{once:true})
    notice();field.focus()
  }
  function recover(items){
    for(const s of items){
      const record=s.queuedChat
      if(s.reviewChat)continue
      const follow=typeof s.followUpDraft==='string'
      if(!Array.isArray(s.events)||(!follow&&(!record||record.follow!==false||s.events.length||s.composer?.files?.length)))continue
      const text=follow?s.followUpDraft:s.composer?.text
      if(typeof text!=='string'||!text.trim())continue
      // Preserve an independent draft and attachments alongside a follow-up.
      // Legacy follow-ups lack model identity and remain available for copying.
      const bound=record?.v===1&&record.follow===follow
      s.reviewChat={text,follow,model:bound?record.model:'',client:bound?record.client:null,
        folder:bound?record.folder:null,turns:s.events.length}
      delete s.queuedChat
      if(follow)delete s.followUpDraft
      else delete s.composer
    }
  }
  function blocked(target,record){
    if(!sessions.includes(target)||target.reviewChat!==record)return 'This draft changed. Reopen the list.'
    if(!record.client||!record.folder)return 'The original model was not saved. Copy this text to a new chat.'
    if(ProjectMemory.missing()||projectKey()!==record.folder||target.path!==(project?.path||'')||
       (target.rootID||'')!==(project?.rootID||''))return 'Reopen the original project first.'
    if(needsModel()||modelKey(config)!==record.client)return 'Select the original model first.'
    if(active||approval||queue.length||pumping||voice.busy||trainingActive||busySetup||
       ProjectMemory.busy()||ForgeComputer.busy()||ForgeComputer.quick()||studio)return 'Finish the current task and return to chat first.'
    if(target.events.length!==record.turns)return 'The conversation changed. Copy the text to a new chat.'
    if(target===session?input.value||attached.length:target.composer?.text||target.composer?.files?.length)
      return 'This conversation has another draft. Save that text elsewhere first or copy this message.'
    if(record.text.length>prefs.budget)return 'Increase the conversation budget in Settings first.'
    return ''
  }
  function reviewActions(items){
    modal.querySelectorAll('[data-review-chat]').forEach(button=>button.onclick=()=>{
      const [target,record]=items[Number(button.dataset.reviewChat)]
      if(button.disabled||!modal.open)return
      const reason=blocked(target,record)
      if(reason){showQueue();return}
      button.disabled=true
      ProjectMemory.capture()
      delete target.reviewChat
      modal.close()
      resetSession(target,{text:record.text,files:[]})
      mode='Chat'
      // Same synchronous text-only dispatch as the live queue. A slash
      // command recovered from a draft must never become a browser request.
      send(null,true).catch(error)
    })
    modal.querySelectorAll('[data-discard-chat]').forEach(button=>button.onclick=()=>{
      const [target,record]=items[Number(button.dataset.discardChat)]
      confirmAction('Discard this unsent message?','Your other drafts and chat history will stay in place.','Discard',()=>{
        if(target.reviewChat!==record||!sessions.includes(target))return
        delete target.reviewChat
        if(target!==session&&!target.events.length&&!target.composer)sessions=sessions.filter(s=>s!==target)
        nav();save()
      })
    })
  }
  function followUp(text){
    if(!active?.fare||!text||!session)return
    if(session.reviewChat)return toast('Review your earlier unsent draft first.')
    if(queue.some(job=>job.target===session))return toast('A follow-up is queued. Open the queue to remove it first.')
    if(queue.length>=6)return showQueue()
    // Reuse the original thread as a text chat only once the reviewed
    // comparison has ended. Never modify a reviewed public request.
    session.followUpDraft=text
    enqueue({target:session,text,folder:projectKey(),client:config,follow:true})
    draft('');save();nav()
    toast('Follow-up queued for this chat after research finishes.')
  }
  function showQueue(){
    const items=reviews().map(s=>[s,s.reviewChat])
    const reviewed=items.map(([s,r],i)=>{
      const reason=blocked(s,r)
      const desc=(r.follow?'Follow-up · ':'')+(r.model||'Earlier draft')+' · '+(s.path?ProjectMemory.title(s.path):'No project')
      return '<section aria-labelledby="reviewTitle'+i+'"><b id="reviewTitle'+i+'">'+esc(r.follow?s.title:'New chat')+'</b>'+
        '<p class="help">'+esc(desc)+'</p><p class="selectable">'+esc(r.text)+'</p>'+
        '<p id="draftHelp'+i+'" class="help">'+esc(reason||'Sends as plain text in this conversation.')+'</p>'+
        '<button class="outline" data-review-chat="'+i+'" aria-describedby="reviewTitle'+i+' draftHelp'+i+'"'+
        (reason?' disabled':'')+'>Send as chat</button> <button data-discard-chat="'+i+'" aria-describedby="reviewTitle'+i+'">Discard…</button></section>'
    }).join('')
    show(items.length?'Review unsent chats':'Queued chats','<div class="bgReading">'+queue.map((job,i)=>
      '<section><b>'+esc(job.follow?'Follow-up here':job.target.title)+'</b><p class="selectable">'+esc(job.text)+'</p>'+
      '<button class="outline" data-dequeue="'+i+'">Remove from queue</button></section>').join('')+
      (items.length?'<p class="help">These messages were paused before sending. Review each one to continue.</p>'+reviewed:'')+
      '</div>'+(queue.length?'<p class="help">Chats run one at a time. Closing Forge saves unsent messages for review.</p>':''))
    reviewActions(items)
    modal.querySelectorAll('[data-dequeue]').forEach(button=>button.onclick=()=>{
      const job=queue.splice(Number(button.dataset.dequeue),1)[0]
      if(!job)return showQueue()
      delete job.target.queuedChat
      if(job?.follow&&session===job.target){
        delete job.target.followUpDraft
        draft([input.value,job.text].filter(Boolean).join('\n'))
      }
      if(queue.length||items.length)showQueue()
      else modal.close()
      nav();save()
    })
    notice()
  }
  function suspend(){
    // End only the pending dispatches. An in-flight request owns its outcome.
    if(!queue.length)return
    const held=queue.splice(0).map(job=>job.target)
    recover(held)
    if(modal.open&&modal.querySelector('[data-dequeue]'))showQueue()
    sync();save()
  }
  function pause(){
    for(const job of queue.splice(0)){
      delete job.target.queuedChat
      if(job.follow&&job.target===session){
        delete job.target.followUpDraft
        draft([input.value,job.text].filter(Boolean).join('\n'))
      }
    }
    nav();save()
    toast('Queue paused. Review the saved drafts before sending.')
  }
  function finish(run){
    if(run?.steering&&!run.cancelled&&!run.declined){
      draft([input.value,run.steering].filter(Boolean).join('\n'))
      toast('This step finished before your update was used. It is in the composer.')
    }
    if(queue.length&&(run.cancelled||run.declined||session?.events.at(-1)?.work?.outcome!=='done'))pause()
  }
  async function pump(){
    if(pumping||active||!queue.length||modal.open||voice.busy||trainingActive)return
    pumping=true
    try{
      const job=queue[0]
      if(ForgeComputer.busy()||ForgeComputer.quick()||!matches(job)||job.follow&&(job.target!==session||input.value.trim()||attached.length)||
         !job.follow&&job.target.composer?.text.trim()!==job.text){pause();return}
      queue.shift()
      delete job.target.queuedChat
      if(job.follow)delete job.target.followUpDraft
      ProjectMemory.capture()
      resetSession(job.target,{text:job.text,files:[]})
      mode='Chat'
      // No suspension between selecting the queued draft and calling send.
      // Never interpret slash commands as tools in this path.
      await send(null,true)
    }finally{pumping=false;sync()}
  }
  function intercept(what,value){
    if(what==='queuedChats'){showQueue();return true}
    if(what==='resume'){
      const target=sessions.find(s=>s.id===value)
      if(target?.reviewChat&&!target.events.length&&!target.composer&&target.reviewChat.folder===projectKey()){
        showQueue();return true
      }
    }
    if(!available())return false
    if(what==='new'){draftChat();return true}
    if(what==='resume'){showHistory(sessions.find(s=>s.id===value));return true}
    return false
  }
  document.querySelector('#modal').addEventListener('close',sync)
  return {sync,notice,intercept,followUp,finish,recover,suspend}
})()
