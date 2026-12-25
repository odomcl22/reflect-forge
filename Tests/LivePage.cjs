// Production agent controller plus native inference adapters. Project tools
// operate only on synthetic strings, never the user's workspace or shell.
'use strict'
const {spawn}=require('node:child_process')
const {createInterface}=require('node:readline')
const path=require('node:path')
const fs=require('node:fs')
const assert=require('node:assert/strict')
require('../UI/agent.js')
const base=path.resolve(__dirname,'../..')
const kind=process.argv[2]||'mlx'
const profile=kind==='mlx'?['.reflect-runtime/bin/python','Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit']:['Bonsai-2.5/runtime/bin/llama-server','Bonsai-2.5/small/original/Qwen3.5-0.8B-Q8_0.gguf']
const child=spawn('build/tests/page-model',[kind,...profile.map(f=>path.join(base,f))],{stdio:['pipe','pipe','inherit']})
const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
async function reply(){
  const {value,done}=await lines.next()
  if(done)throw Error('Native model transport ended')
  const parsed=JSON.parse(value)
  if(parsed.error)throw Error(parsed.error)
  return parsed
}
async function run(){
  const goal='Design a web page called Orchard with a heading, a button to count apples, and a visible counter that starts at zero. Make the button functional.'
  let content='',stats
  assert.equal((await reply()).ready,'yes')
  const answer=await ReflectAgent.run({mode:'Agent',folder:'Disposable',history:[{role:'user',content:goal}],check(){},
    onProgress(p){stats=p;console.log(p.phase,p.calls,p.actions,p.text)},
    async chat(messages){
      child.stdin.write(JSON.stringify(messages)+'\n')
      return (await reply()).text
    },
    async perform(name,args){
      if(name==='list')return {entries:[],truncated:false}
      assert.equal(args.path,'index.html')
      if(name==='propose'){
        assert.equal(args.createOnly,true)
        assert.equal(content,'')
        content=args.content
        return {path:args.path,applied:true,verified:true}
      }
      if(name==='read')return {content,truncated:false}
      throw Error('Unexpected action in test')
    }
  })
  assert.deepEqual(stats.paths,['index.html'])
  assert.match(content,/orchard/i)
  assert.match(content,/<button\b/i)
  assert.match(content,/<script\b/i)
  fs.writeFileSync('build/tests/'+kind+'-page.txt',content)
  console.log(answer)
  console.log('PASS',kind,'live model produced one page for simulated approval and read-back,',stats.calls,'model calls and',stats.actions,'tools')
}
run().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>child.stdin.end())
