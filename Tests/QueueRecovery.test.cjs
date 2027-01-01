'use strict'
// Exercise the production queue using inert controls and a fresh JS context
// per launch. Only the serializable session list crosses a launch boundary.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const code=fs.readFileSync(require.resolve('../UI/background.js'),'utf8')
const clone=value=>JSON.parse(JSON.stringify(value))
const client={kind:'gguf',model:'Local',endpoint:'',file:'/models/a.gguf',key:'private-test-key'}
const project={rootID:'A',path:'/a'}
const owner={id:'current',title:'Search',path:project.path,rootID:project.rootID,events:[{type:'user',text:'Question'}]}
const hostile='/web click <button>Buy</button> & "offer"'
function launch(seed=[owner]){
  const controls={},callbacks=[],actions=[],messages=[]
  const element=()=>({value:'',focus(){},classList:{toggle(){}},setAttribute(k,v){this[k]=v}})
  const modal=controls['#modal']={open:false,
    addEventListener(type,fn,opts){callbacks.push({fn,once:opts?.once})},
    querySelectorAll(q){return actions.filter(x=>x.q===q)},
    querySelector(){return null},
    close(){
      this.open=false
      for(const cb of [...callbacks]){
        if(cb.once)callbacks.splice(callbacks.indexOf(cb),1)
        cb.fn()
      }
    }}
  controls['#queuedChats']=element()
  const $=key=>controls[key]
  const state={$,document:{querySelector:$,createElement:element},modal,queueMicrotask,
    prefs:{budget:8000},input:element(),sessions:clone(seed),attached:[],voice:{busy:false},
    project:clone(project),active:null,approval:null,busySetup:false,trainingActive:false,mode:'Agent',studio:'',
    config:clone(client),ForgeComputer:{busy:()=>false,quick:()=>false},
    ProjectMemory:{missing:()=>false,busy:()=>false,title:path=>path,edited(){},
      capture(){if(state.session&&state.input.value)state.session.composer={text:state.input.value,files:[...state.attached]}}},
    needsModel:()=>false,rpc:async()=>{},save(){},toast(){},id:()=>String(state.sessions.length+1),
    btn:()=>'',esc:s=>String(s).replaceAll('<','&lt;').replaceAll('>','&gt;'),
    draft:text=>{state.input.value=text},
    nav:()=>state.api.sync(),error:e=>{throw e},
    resetSession(target,c){state.session=target;state.attached=c.files;state.input.value=c.text},
    send:async (...args)=>{messages.push({args,mode:state.mode,text:state.input.value,id:state.session.id})},
    confirmAction:(title,desc,button,fn)=>{state.accept=fn},
    show(title,html){
      modal.open=true;modal.html=html
      if(html.includes('id="nextPrompt"')){
        controls['#nextPrompt']=element()
        controls['#sendLater']=element()
      }
      actions.length=0
      for(const match of html.matchAll(/<button[^>]*data-(review-chat|discard-chat|dequeue)="(\d+)"([^>]*)>/g)){
        const name=match[1].replace(/-c/g,'C')
        actions.push({q:'[data-'+match[1]+']',dataset:{[name]:match[2]},disabled:match[3].includes('disabled')})
      }
    }
  }
  state.session=state.sessions.find(x=>x.id==='current')
  state.api=vm.runInNewContext(code+'\nForgeBackground',state)
  state.api.recover(state.sessions);state.api.sync()
  return Object.assign(state,{messages,
    showQueue(){state.api.intercept('queuedChats')},
    button(name='review-chat',n=0){return modal.querySelectorAll('[data-'+name+']')[n]},
    add(){
      state.active={clock:{},fare:true};state.api.intercept('new')
      const field=$('#nextPrompt');field.value=hostile;field.oninput();$('#sendLater').onclick()
    }})
}

;(async()=>{
  const sleep=launch();sleep.add();sleep.api.followUp('Remember this too')
  sleep.api.suspend();sleep.api.suspend()
  sleep.active=null;sleep.api.sync();await Promise.resolve()
  assert.equal(sleep.$('#queuedChats').textContent,'2 to review')
  assert.equal(sleep.messages.length,0)
  assert.equal(sleep.session.reviewChat.text,'Remember this too')
  assert.equal(sleep.sessions[0].reviewChat.text,hostile)
  const current=launch();current.add();current.api.followUp('Please compare prices')
  assert.equal(current.$('#queuedChats').textContent,'2 queued')
  const snapshot=clone(current.sessions)
  assert(!JSON.stringify(snapshot).includes('private-test-key'))
  snapshot[1].composer={text:'Unrelated note',files:['keep.txt']}
  const restored=launch(snapshot),item=restored.sessions[0]
  const before=clone(restored.sessions)
  restored.api.recover(restored.sessions)
  assert.deepEqual(clone(restored.sessions),before)
  assert.equal(item.reviewChat.text,hostile)
  assert.equal(restored.session.reviewChat.text,'Please compare prices')
  assert.deepEqual(restored.session.composer,snapshot[1].composer)
  assert.equal(restored.$('#queuedChats').textContent,'2 to review')
  assert(restored.api.intercept('resume',item.id));assert(restored.modal.open)
  assert(restored.modal.html.includes('&lt;button&gt;')&&!restored.modal.html.includes('<button>Buy'))
  assert(restored.modal.html.includes('aria-describedby='))
  restored.modal.close()
  await Promise.resolve()
  assert.deepEqual(restored.messages,[])
  const again=launch(restored.sessions)
  again.input.value='Unrelated note';again.attached=['keep.txt'];again.showQueue()
  assert(again.button('review-chat',1).disabled)
  const submit=again.button()
  assert(!submit.disabled)
  submit.onclick();submit.onclick()
  assert.deepEqual(again.messages,[{args:[null,true],mode:'Chat',text:hostile,id:item.id}])
  assert.deepEqual(again.sessions[1].composer,snapshot[1].composer)
  assert(!again.sessions[0].reviewChat)
  assert.equal(launch(again.sessions).$('#queuedChats').textContent,'1 to review')
  for(const change of [
    s=>{s.project.rootID='B'},s=>{s.project.path='/other'},s=>{s.project=null},
    s=>{s.config.file='/models/other.gguf'},s=>{s.config.model='other'},s=>{s.config.kind='cli'},
    s=>{s.config.endpoint='http://localhost:1234'},s=>{s.config.adapter='custom'},
    s=>{s.sessions[0].rootID='B'},s=>{s.sessions[0].path='/other'},s=>{s.sessions[0].events.push({})},
    s=>{s.ProjectMemory.missing=()=>true},s=>{s.ProjectMemory.busy=()=>true},
    s=>{s.needsModel=()=>true},s=>{s.active={}},s=>{s.approval={}},s=>{s.busySetup=true},
    s=>{s.prefs.budget=2},s=>{s.sessions[0].composer={text:'Another prompt'}},
    s=>{s.ForgeComputer.quick=()=>true}
  ]){
    const s=launch(snapshot);s.showQueue()
    const button=s.button();assert(!button.disabled)
    change(s);button.onclick()
    assert(s.button().disabled,String(change));assert.equal(s.messages.length,0)
    assert.equal(s.sessions[0].reviewChat.text,hostile)
  }
  const legacy=launch([{...owner,followUpDraft:'Legacy text'}])
  legacy.showQueue()
  assert(legacy.button().disabled);assert(legacy.modal.html.includes('Legacy text'))
  legacy.button('discard-chat').onclick()
  assert(legacy.session.reviewChat);legacy.accept();assert(!legacy.session.reviewChat)
  assert.deepEqual(legacy.session.events,owner.events)
  const following=launch(snapshot)
  following.input.value='typing';following.showQueue();assert(following.button('review-chat',1).disabled)
  const only=launch();only.active={clock:{},fare:true};only.api.followUp('Any earlier flight?')
  const fresh=launch(only.sessions);fresh.showQueue();fresh.button().onclick()
  assert.deepEqual(fresh.messages,[{args:[null,true],mode:'Chat',text:'Any earlier flight?',id:owner.id}])
  assert(!fresh.session.reviewChat&&!fresh.session.followUpDraft)
  const plain=launch([{...owner,composer:{text:'Plain draft',files:[]}}])
  assert.equal(plain.session.composer.text,'Plain draft');assert(plain.$('#queuedChats').hidden)
  const stopped=launch();stopped.add();stopped.api.finish({cancelled:true})
  assert(!stopped.sessions[0].queuedChat);assert.equal(stopped.sessions[0].composer.text,hostile)
  const removed=launch();removed.add();removed.showQueue();removed.button('dequeue').onclick()
  assert(!removed.sessions[0].queuedChat);assert.equal(removed.sessions[0].composer.text,hostile)
  const automatic=launch();automatic.add();automatic.active=null;automatic.api.sync()
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(automatic.messages.length,1);assert(!automatic.session.queuedChat)
  console.log('PASS queued chat recovery, approval expiry, explicit text-only send, original model and project, preserved drafts, stale views and cancellation')
})().catch(e=>{console.error(e);process.exitCode=1})
