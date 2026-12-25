// Real local inference, the production agent controller and a narrow trial
// policy. The original user request is fixed. Only the controller may add one
// machine diagnostic, and only a failed check authorizes a second model call.
'use strict'
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict')
const {spawnSync}=require('node:child_process')
const {createHash}=require('node:crypto')
require('../UI/agent.js')
const base=path.resolve(__dirname,'..')
const kind=process.argv[2]
assert(['mlx','gguf'].includes(kind)&&[4,6].includes(process.argv.length),
  'Use node Tests/RecoverGame.cjs mlx|gguf FRESH_OUT [RUNTIME MODEL]')
const profile=kind==='mlx'?['../.reflect-runtime/bin/python','../Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit']:
  ['../Bonsai-2.5/runtime/bin/llama-server','../Bonsai-2.5/small/original/Qwen3.5-0.8B-Q8_0.gguf']
const paths=profile.map((p,i)=>process.argv[4+i]?path.resolve(process.argv[4+i]):path.resolve(base,p))
const goal='Build and test a tiny browser game called Orbit Rally. Let me play paddle tennis against the computer with the arrow keys and show the score.'
const binary=name=>path.join(base,'build/tests',name)
const sha=data=>createHash('sha256').update(data).digest('hex')
const hash=file=>sha(fs.readFileSync(file))
const now=()=>new Date().toISOString()
const files=['UI/agent.js','UI/tasks.js','Sources/Models.swift','Sources/Workspace.swift','Sources/GameCheck.swift',
  'Tests/GameCheckTests.swift','Tests/RecoveryWorkspace.swift','Tests/RecoverGame.cjs','Tests/SmallTransport.swift',
  'Sources/MLX.swift','Sources/GGUF.swift','Runtime/mlx_worker.py']
const hashes=Object.fromEntries(files.map(file=>[file,hash(path.join(base,file))]))
const toolHashes=Object.fromEntries(['RecoveryWorkspace','SmallTransport','game-check'].map(f=>[f,hash(binary(f))]))
for(const file of paths)fs.accessSync(file,fs.constants.R_OK)
const output=path.resolve(process.argv[3]),project=path.join(output,'Project')
const file=path.join(project,'index.html'),record=path.join(output,'trial.json')
fs.mkdirSync(output,{mode:0o700})
fs.mkdirSync(project,{mode:0o700})
const log={goal,model:path.basename(paths[1]),provider:kind,repairGame:true,started:now(),hashes,toolHashes,
  calls:[],progress:[],tools:[],versions:[]}
const save=()=>fs.writeFileSync(record,JSON.stringify(log,null,2)+'\n')
const budget=16000
let phase='list',candidate,expected,reason,failedSHA256
function savedFile(){
  assert(fs.lstatSync(project).isDirectory())
  assert.deepEqual(fs.readdirSync(project),['index.html'])
  const stat=fs.lstatSync(file)
  assert(stat.isFile()&&stat.nlink===1&&stat.size<=512*1024)
  assert.equal(hash(file),log.fileSHA256)
  assert.deepEqual(fs.readFileSync(file),Buffer.from(expected))
}
function invoke(name,argv,input,timeout=30000){
  assert.equal(hash(binary(name)),toolHashes[name])
  const proc=spawnSync(binary(name),argv,{cwd:base,input:input?JSON.stringify(input):undefined,timeout,maxBuffer:4*1024*1024})
  if(proc.error)throw proc.error
  if(proc.signal)throw Error(name+' terminated: '+proc.signal)
  return proc
}
async function chat(messages){
  const i=log.calls.length
  assert(i<2 && phase==='draft')
  if(i){
    assert(reason)
    assert.deepEqual(messages,ForgeTasks.repairPrompt(goal,'',reason,candidate,budget))
  }else assert.deepEqual(messages,ForgeTasks.gamePrompt(goal,''))
  if(failedSHA256)savedFile()
  const outputFile=i?'model-output-2.txt':'model-output.txt'
  const call={messages,started:now(),outputFile}
  log.calls.push(call)
  save()
  const proc=invoke('SmallTransport',[kind,...paths],messages,600000)
  fs.writeFileSync(path.join(output,outputFile),proc.stdout,{flag:'wx'})
  call.sha256=sha(proc.stdout)
  call.status=proc.status
  call.ended=now()
  call.elapsedMs=Date.parse(call.ended)-Date.parse(call.started)
  save()
  if(proc.status!==0)throw Error(proc.stderr.toString().slice(-2000)||'Model transport stopped.')
  const reply=new TextDecoder('utf-8',{fatal:true}).decode(proc.stdout)
  candidate=ForgeTasks.pageSource(reply)
  reason=ForgeTasks.pageIssue(candidate)
  if(reason)call.sourceIssue=reason
  else phase='propose'
  save()
  return reply
}
async function perform(name,args){
  assert.equal(name,phase)
  assert(['list','propose','read','gameCheck'].includes(name))
  const request={name,args}
  const action={...request,started:now()}
  log.tools.push(action)
  save()
  try {
    if(name==='list')assert.deepEqual(args,{path:'.'})
    else if(name==='propose' && !expected){
      assert(candidate&&!reason)
      assert.deepEqual(args,{path:'index.html',content:candidate,createOnly:true})
    }else{
      savedFile()
      if(name==='propose'){
        assert(failedSHA256 && log.calls.length===2 && log.versions.length===1 && candidate!==expected)
        assert.equal(failedSHA256,log.fileSHA256)
        assert.deepEqual(args,{path:'index.html',expected,find:expected,replace:candidate})
        action.failedSHA256=request.failedSHA256=failedSHA256
        failedSHA256=null
      }else if(name==='read')assert.deepEqual(args,{path:'index.html',count:2000})
      else assert.deepEqual(args,{path:'index.html'})
    }
    const proc=name==='gameCheck'?invoke('game-check',['--check',file]):invoke('RecoveryWorkspace',[project],request)
    if(!proc.stdout.length)throw Error(proc.stderr.toString().slice(-1500)||'No host result')
    const result=action.result=JSON.parse(proc.stdout)
    if(name!=='gameCheck')assert.equal(proc.status,0)
    if(name==='list'){
      assert.deepEqual(result.entries,[])
      assert.equal(result.truncated,false)
      phase='draft'
    }else if(name==='propose'){
      assert(result.applied&&result.verified)
      expected=candidate
      log.fileSHA256=sha(expected)
      savedFile()
      log.versions.push({call:log.calls.length,sha256:log.fileSHA256})
      phase='read'
    }else if(name==='read'){
      assert.equal(result.truncated,false)
      assert.equal(result.content,expected)
      phase='gameCheck'
    }else{
      savedFile()
      assert([0,1].includes(proc.status)&&proc.status===result.exitCode&&result.passed===(proc.status===0)&&!result.error)
      action.testedSHA256=log.fileSHA256
      if(proc.status===1&&log.calls.length===1){
        failedSHA256=log.fileSHA256
        reason=(result.errors?.length?result.errors.join(' '):String(result.output||'Browser check failed.')).slice(0,600)
        phase='draft'
      }else phase=result.passed?'passed':'failed'
    }
    return result
  }catch(error){
    phase='blocked'
    action.error=error.message
    throw error
  }finally{action.ended=now();save()}
}
ReflectAgent.run({mode:'Agent',folder:'Project',history:[{role:'user',content:goal}],repairGame:true,budget,chat,perform,
  check(){},onProgress:p=>{log.progress.push(p);console.log(p.phase,p.calls,p.text);save()}})
.then(answer=>{assert.equal(phase,'passed');savedFile();log.answer=answer;console.log(answer)})
.catch(error=>{log.error=error.message;console.error(error.message);process.exitCode=1})
.finally(()=>{log.finished=now();log.elapsedMs=Date.parse(log.finished)-Date.parse(log.started);save()})
