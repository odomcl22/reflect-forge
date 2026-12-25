// A fresh, one-user-prompt trial with the production model transport and
// controller. Only create index.html in an empty project and an isolated
// browser check are preapproved. --replay-small reuses the verified bytes of
// one previously rejected model answer without starting a model.
'use strict'
const fs=require('node:fs'),path=require('node:path'),{spawn,spawnSync}=require('node:child_process')
const {createHash}=require('node:crypto')
const assert=require('node:assert/strict')
require('../UI/agent.js')
const base=path.resolve(__dirname,'..')
const small=process.argv[2]==='--small-game'
const replay=process.argv[2]==='--replay-small'
const kind=replay?'offline-replay':small?process.argv[3]:'bonsai'
const profile=kind==='mlx'?['../.reflect-runtime/bin/python','../Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit']:['../Bonsai-2.5/runtime/bin/llama-server','../Bonsai-2.5/small/original/Qwen3.5-0.8B-Q8_0.gguf']
if(small)assert(['mlx','gguf'].includes(kind)&&[5,7].includes(process.argv.length))
if(replay)assert.equal(process.argv.length,5)
const paths=small?profile.map((p,i)=>path.resolve(process.argv[5+i]||p)):[]
const output=path.resolve(process.argv[small||replay?4:2])
const kit=path.resolve(process.argv[3]||'../Bonsai-2.5')
const version=replay?null:small?path.basename(paths[1]):process.argv[4]||'V18 Lattice'
const previous=!small&&!replay&&process.argv[5]&&path.resolve(process.argv[5])
const project=path.join(output,'Project')
const goal='Build and test a tiny browser game called Orbit Rally. Let me play paddle tennis against the computer with the arrow keys and show the score.'
if(replay)fs.mkdirSync(output)
fs.mkdirSync(project,{recursive:true})
assert.deepEqual(fs.readdirSync(project),[])
const hash=f=>createHash('sha256').update(fs.readFileSync(f)).digest('hex')
const files=['UI/agent.js','UI/tasks.js','Sources/Models.swift','Sources/Workspace.swift','Sources/GameCheck.swift','Tests/LiveGame.cjs','Tests/GameCheckTests.swift','Tests/TrialWorkspace.swift']
if(!replay)files.push(...(small?['Tests/SmallTransport.swift','Sources/MLX.swift','Sources/GGUF.swift','Runtime/mlx_worker.py']:['Tests/BonsaiTransport.swift']))
const log={goal,model:version,started:new Date().toISOString(),hashes:Object.fromEntries(files.map(f=>[f,hash(path.join(base,f))])),progress:[],calls:[],tools:[]}
log.provider=kind
const record=path.join(output,'trial.json')
const transcript=path.join(output,'model-output.txt')
fs.writeFileSync(record,'',{flag:'wx'})
fs.writeFileSync(transcript,'',{flag:'wx'})
const save=()=>fs.writeFileSync(record,JSON.stringify(log,null,2)+'\n')
const binary=f=>path.join(base,'build/tests',f)
async function chat(messages){
  assert.equal(log.calls.length,0,'One model answer per trial')
  assert.deepEqual(messages.filter(m=>m.role==='user'),[{role:'user',content:goal}])
  if(replay){
    assert(!log.replay,'One recorded answer per replay')
    const folder=path.resolve(process.argv[3])
    const source=path.join(folder,'trial.json')
    const prior=JSON.parse(fs.readFileSync(source,'utf8'))
    assert(prior.finished && ['mlx','gguf'].includes(prior.provider))
    assert.equal(prior.goal,goal)
    assert.equal(prior.calls.length,1)
    const [call]=prior.calls
    assert.equal(call.status,0)
    assert.deepEqual(call.messages,messages)
    assert.deepEqual(prior.tools.map(t=>t.name),['list'])
    assert.equal(prior.error,'The page draft did not pass the source check. Expected a complete HTML document including body and closing tags.')
    const bytes=fs.readFileSync(path.join(folder,'model-output.txt'))
    assert.equal(createHash('sha256').update(bytes).digest('hex'),call.sha256)
    const reply=bytes.toString('utf8')
    assert(ForgeTasks.pageSource(reply),'The current parser requires one complete document')
    log.model=prior.model
    log.replay={provider:prior.provider,trialSHA256:hash(source),sha256:call.sha256,messages}
    fs.writeFileSync(transcript,bytes)
    save()
    return reply
  }
  const request={messages,started:new Date().toISOString()}
  log.calls.push(request)
  save()
  console.log('Input',messages)
  const argv=small?[kind,...paths]:[kit,version]
  if(previous){
    // Extend a capped 0.5 answer with exactly its original assistant prefix.
    // Never overwrite the first trace or send a coaching turn.
    const prior=JSON.parse(fs.readFileSync(path.join(previous,'trial.json'),'utf8'))
    const prefix=path.join(previous,'model-output.txt')
    assert(prior.finished && /Bonsai reached its token limit \(2048\)/.test(prior.error))
    assert.equal(prior.model,version)
    assert.equal(prior.goal,goal)
    assert.equal(prior.calls.length,1)
    assert.deepEqual(prior.calls[0].messages,messages)
    assert.deepEqual(prior.tools.map(t=>t.name),['list'])
    assert.equal(hash(prefix),prior.calls[0].sha256)
    const copy=path.join(output,'assistant-prefix.txt')
    fs.copyFileSync(prefix,copy,fs.constants.COPYFILE_EXCL)
    assert.equal(hash(copy),prior.calls[0].sha256)
    request.continuedFrom={blocks:4,sha256:hash(copy)}
    save()
    argv.push(copy)
  }
  const child=spawn(binary(small?'SmallTransport':'BonsaiTransport'),argv,{stdio:['pipe','pipe','pipe']})
  let errors=''
  child.stdout.on('data',chunk=>fs.appendFileSync(transcript,chunk))
  child.stderr.on('data',chunk=>errors+=chunk)
  child.stdin.end(JSON.stringify(messages))
  const status=await new Promise((resolve,reject)=>{child.on('error',reject);child.on('close',resolve)})
  request.ended=new Date().toISOString()
  request.elapsedMs=Date.parse(request.ended)-Date.parse(request.started)
  request.sha256=hash(transcript)
  if(previous){
    const prefix=fs.readFileSync(argv[2])
    assert(fs.readFileSync(transcript).subarray(0,prefix.length).equals(prefix))
  }
  request.status=status
  save()
  if(status!==0)throw Error(errors||'Model transport stopped')
  return fs.readFileSync(transcript,'utf8')
}
async function perform(name,args){
  const action={name,args,started:new Date().toISOString()}
  log.tools.push(action);save()
  let proc
  if(name==='gameCheck'){
    assert.equal(args.path,'index.html')
    const file=path.join(project,'index.html')
    assert.equal(hash(file),log.fileSHA256)
    proc=spawnSync(binary('game-check'),['--check',file],{encoding:'utf8',timeout:30000})
  }else{
    assert(['list','read','propose'].includes(name))
    proc=spawnSync(binary('TrialWorkspace'),[project],{input:JSON.stringify({name,args}),encoding:'utf8'})
  }
  if(proc.error)throw proc.error
  if(!proc.stdout)throw Error(proc.stderr||'No host result')
  action.result=JSON.parse(proc.stdout)
  if(name==='propose')log.fileSHA256=hash(path.join(project,'index.html'))
  save()
  return action.result
}
ReflectAgent.run({mode:'Agent',folder:'Project',history:[{role:'user',content:goal}],check(){},
  chat,perform,onProgress:p=>{log.progress.push(p);console.log(p.phase,p.text);save()}})
.then(answer=>{log.answer=answer;console.log(answer)})
.catch(error=>{log.error=error.message;console.error(error.message);process.exitCode=1})
.finally(()=>{log.finished=new Date().toISOString();save()})
