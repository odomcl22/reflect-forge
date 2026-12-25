// One live model, a synthetic project, and a single user prompt. The only
// accepted action is a proposed new hello.txt with known test content.
const {spawn}=require('node:child_process')
const {createInterface}=require('node:readline')
const path=require('node:path')
const assert=require('node:assert/strict')
require('../UI/agent.js')
const base=path.resolve(__dirname,'../..')
const child=spawn('build/tests/page-model',['mlx',path.join(base,'.reflect-runtime/bin/python'),path.join(base,'Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit')],{stdio:['pipe','pipe','inherit']})
const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
async function reply(){
  const {value,done}=await lines.next()
  if(done)throw Error('Transport closed')
  const result=JSON.parse(value)
  if(result.error)throw Error(result.error)
  return result
}
async function run(){
  const goal='Create hello.txt with the single word Orchard. Use the propose tool. Once the edit is applied, reply with a one-line summary.'
  let body='',calls=0
  assert.equal((await reply()).ready,'yes')
  const answer=await ReflectAgent.run({mode:'Agent',folder:'Sample',history:[{role:'user',content:goal}],limit:4,check(){},
    async chat(m){
      calls++
      child.stdin.write(JSON.stringify(m)+'\n')
      const out=(await reply()).text
      console.log('Call',calls,out.slice(0,200))
      return out
    },async perform(name,args){
      if(name==='list')return {entries:body?[{name:'hello.txt',directory:false}]:[],truncated:false}
      if(name==='read'&&args.path==='hello.txt'&&body)return {content:body,truncated:false}
      if(name==='propose'&&args.path==='hello.txt'&&args.content?.trim()==='Orchard'&&!body){
        body=args.content
        return {path:args.path,applied:true,verified:true}
      }
      if(name==='propose'&&args.find&&!body)throw Error('Read an existing file before replacing text.')
      throw Error('Unavailable action on sample data.')
    }
  })
  assert.equal(body.trim(),'Orchard')
  assert.ok(calls>1)
  console.log('PASS One user prompt, live MLX, simulated edit,',calls,'calls.',answer.slice(0,180))
}
run().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>child.stdin.end())
