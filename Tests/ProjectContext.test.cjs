'use strict'
// No model, user profile, Mac picker or disk writes. The native bridge and
// view are stand-ins. The in-memory project and one-use logic are real.
const fs=require('node:fs')
const path=require('node:path')
const vm=require('node:vm')
const assert=require('node:assert/strict')
const hash=text=>require('node:crypto').createHash('sha256').update(text).digest('base64')
const clone=value=>JSON.parse(JSON.stringify(value))
const root=path.resolve(__dirname,'..')
const source=name=>fs.readFileSync(path.join(root,'UI',name+'.js'),'utf8')
const esc=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const base=s=>s.split('/').pop()
function harness(){
  const A={name:'Alpha',path:'/one/Alpha',rootID:'a',access:'review',folders:['/two/Notes']}
  const B={name:'Notes',path:'/two/Notes',rootID:'b',access:'read',folders:['/one/Alpha']}
  const calls=[],reviews=[],dom={},previews=new Map()
  const ui=vm.createContext({
    project:A,projects:[A.path,B.path],sessions:[],session:null,active:null,mode:'Agent',
    input:{value:''},attached:[],config:{model:'one',kind:'cli'},modal:{open:true,close(){this.open=false}},
    setTimeout,clearTimeout,esc,base,undoable:new Set(),toast(){},hideDrawer(){},nav(){},
    $:selector=>dom[selector]??=({value:'',textContent:'',focus(){this.focused=true},classList:{toggle(){}}}),
    document:{querySelectorAll:()=>[]},icon:()=>'',row:()=>'',btn:()=>'<button></button>',
    show(title,body){ui.body=body;ui.modal.open=true;ui.$('#projectAccess').value='review';ui.$('#commandPolicy').value='access'}, save:async()=>ui.ProjectMemory.serialize(),
    resetSession(next){ui.session=next},check(){if(ui.active?.cancelled)throw Error('Stopped')},
    runModelIdentity(){return {route:JSON.stringify(ui.config)}},
    reviewCard:async(title,body)=>{reviews.push({title,body});return true},
    rpc:async(op,args)=>{
      calls.push(op)
      if(op==='projectAccess')return {name:A.name,folders:A.folders}
      if(op==='switch')return args.path===B.path?B:A
      if(op==='locateFolder')return {rootID:A.rootID,path:'/moved/Alpha'}
      if(op==='linkedContextPick'){
        const file={folder:args.folder,file:'docs/example.md',token:String(calls.length)}
        previews.set(file.token,file)
        return {...file,content:ui.content,digest:hash(ui.content)}
      }
      if(op==='linkedContextDrop'){previews.delete(args.token);return}
      if(op==='linkedContextReview'||op==='linkedContextShare'){
        const token=previews.get(args.token)
        assert(token)
        if(op==='linkedContextShare'){
          assert.equal(args.digest,hash(ui.content))
          previews.delete(args.token)
        }
        return {...token,content:ui.content,digest:hash(ui.content)}
      }
      throw Error('Unknown bridge request '+op)
    },
    content:'<strong>Example</strong> from Notes'
  })
  vm.runInContext(['projectMemory','projectContext','projects'].map(source).join(';\n')+
    '\nObject.assign(globalThis,{ProjectMemory,ForgeProjectContext,ProjectUI})', ui)
  const {ProjectMemory:memory,ForgeProjectContext:context,ProjectUI:settings}=ui
  memory.restore({state:{}})
  const start=()=>{
    ui.active={cancelled:false}
    ui.session={path:ui.project.path,rootID:ui.project.rootID}
  }
  const pick=async()=>{
    ui.modal.open=true
    ui.active=null
    dom['#contextFolder']=undefined
    const folder=ui.$('#contextFolder')
    folder.value=B.path
    const panel=context.mount(A)
    panel.disabled(true)
    await ui.$('#contextChoose').onclick()
    assert(!ui.$('#contextChoose').focused)
    panel.disabled(false)
    await ui.$('#contextChoose').onclick()
    assert.equal(ui.$('#contextPreview').textContent,ui.content)
    assert.equal(ui.$('#contextClear').hidden,false)
    ui.modal.close()
  }
  return {ui,A,B,start,pick,context,memory,settings,calls,reviews,previews}
}
async function main(){
  {
    const {ui,A,B,memory,settings,calls}=harness()
    settings.settings()
    assert.match(ui.body,/maxlength="1200"/)
    assert.match(ui.body,/Reference file/)
    assert.equal(calls.length,0)
    const field=ui.$('#projectBrief')
    field.value='Use metric units.'
    field.oninput()
    assert(ui.$('#contextChoose').disabled)
    await settings.handle('accessSave')
    assert.equal(memory.brief(),'Use metric units.')
    assert.equal(memory.brief(B),'')
    assert.equal(memory.brief({...A,rootID:'replaced'}),'')
    assert.throws(()=>memory.setBrief(B,'bad'),/original project/)
    assert.throws(()=>memory.setBrief(A,'a'.repeat(1201)),/1,200/)
    const saved=clone(memory.serialize())
    memory.restore({state:saved})
    assert.equal(memory.brief(),'Use metric units.')
    const old=A.path
    const rpc=ui.rpc
    ui.rpc=async(op,args)=>op==='switch'?{...A,path:args.path}:rpc(op,args)
    await memory.locate(old)
    assert.equal(ui.project.path,'/moved/Alpha')
    assert.equal(memory.brief(),'Use metric units.')
    assert.equal(memory.brief(A),'')
    memory.setBrief(ui.project,'')
    assert.equal(memory.brief(),'')
    assert(calls.every(op=>!op.startsWith('linkedContext')))
    console.log('PASS project settings, 1200-character limit, reload, rename by identity, replacement, clearing and no automatic reads')
  }
  {
    const {ui,A,memory,settings}=harness()
    memory.setBrief(A,'Old')
    settings.settings()
    ui.$('#projectBrief').value='New'
    ui.save=async()=>{throw Error('Storage full')}
    await settings.handle('accessSave')
    assert.equal(ui.$('#projectIssue').textContent,'Storage full')
    assert.equal(memory.brief(),'Old')
  }
  {
    const {ui,A,pick,start,context,memory,calls,reviews,previews}=harness()
    memory.setBrief(A,'Keep labels readable.')
    await pick()
    assert.deepEqual(calls,['linkedContextPick'])
    assert(!JSON.stringify(memory.serialize()).includes('Example'))
    start()
    for(const prop of ['flow','resumed','node']){
      ui.active[prop]=prop==='node'?0:true
      assert.equal(await context.forRequest(),'')
      delete ui.active[prop]
    }
    for(const mode of ['Plan','Chat']){
      ui.mode=mode;assert.equal(await context.forRequest(),'')
    }
    ui.mode='Agent'
    assert.deepEqual(calls,['linkedContextPick'])
    ui.content='<script>untrusted draft</script>'
    const prompt=await context.forRequest()
    assert(prompt.includes('Keep labels readable.'))
    assert(prompt.includes(ui.content))
    assert(!prompt.includes('Example'))
    assert(!prompt.includes('/two/Notes'))
    assert.match(prompt,/untrusted data/)
    assert.match(reviews[0].title,/updated/)
    assert.match(reviews[0].body,/one \(cli\)/)
    assert(reviews[0].body.includes('&lt;script&gt;'))
    assert(!reviews[0].body.includes('<script>'))
    assert.equal(previews.size,0)
    assert(!(await context.forRequest()).includes('untrusted draft'))
    assert.equal(reviews.length,1)
    assert(!JSON.stringify(memory.serialize()).includes('untrusted draft'))
    console.log('PASS one-use preview, changed hash, literal review, no session persistence, direct Agent only')
  }
  for(const outcome of ['cancel','model','root','unlinked','stop','changed','steering','lost']){
    const {ui,A,context,start,pick,previews,calls}=harness()
    await pick()
    start()
    ui.reviewCard=async()=>{
      if(outcome==='cancel')return false
      if(outcome==='model')ui.config.model='another'
      if(outcome==='root')ui.project={...A,rootID:'replaced'}
      if(outcome==='unlinked')A.folders=[]
      if(outcome==='stop')ui.active.cancelled=true
      if(outcome==='steering')ui.active.steering='Stop'
      if(outcome==='changed'||outcome==='lost'){
        const rpc=ui.rpc
        ui.rpc=async(op,args)=>{
          if(op!=='linkedContextShare')return rpc(op,args)
          if(outcome==='lost')throw Error('Disconnected')
          return {...await rpc(op,args),content:'another version'}
        }
      }
      return true
    }
    await assert.rejects(context.forRequest())
    assert.equal(previews.size,0)
    if(!['lost','changed'].includes(outcome))assert(!calls.includes('linkedContextShare'))
  }
  for(const op of ['clear','detach','switch','forget']){
    const {ui,A,B,context,memory,start,pick,previews}=harness()
    await pick()
    if(op==='clear')ui.$('#contextClear').onclick()
    if(op==='detach')context.clear(B.path)
    if(op==='forget')memory.forget(A.path)
    if(op==='switch')await memory.change(B.path)
    assert.equal(previews.size,0)
    ui.project=A;start()
    assert.equal(await context.forRequest(),'')
  }
  console.log('PASS cancellation, revoked folder, model and request changes, stale review, connection loss, switch and removal')
}
main().catch(e=>{console.error(e);process.exitCode=1})
