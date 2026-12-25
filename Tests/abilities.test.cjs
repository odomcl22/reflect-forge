'use strict'
// Exercise the production registry and agent loop with an in-memory model and
// ability host. Nothing here opens a browser, starts a server or controls a Mac.
const assert=require('node:assert/strict')
const R=require('../UI/registry.js')
require('../UI/agent.js')
const {run}=globalThis.ReflectAgent
const live=[{id:'notes',tools:[{name:'count'}]}]
const tools=R.live({web:true,desktop:true},live,true)
const names=list=>list.map(t=>t.name).sort()
const allowed=(name,args)=>!!tools.find(t=>t.name===name).validate(args)
const tool=(tool,args)=>JSON.stringify({tool,args})
const query=tool('webSearch',{query:'Release notes'})
const list=tool('mcpList',{server:'notes'})
const count=tool('mcpCall',{server:'notes',name:'count',arguments:{text:'One two'}})
const observe=tool('desktop',{op:'observe'})
const question=tool('askUser',{question:'Which target?',options:['Mac','PC']})

function registry(){
  const pkg=R.parsePlugin(JSON.stringify(R.research))
  assert.deepEqual(pkg,R.research)
  const missingID={...pkg}
  delete missingID.id
  const child=p=>({...pkg,skills:[{...pkg.skills[0],...p}]})
  for(const manifest of [
    null,[],missingID,...[null,true,['slug'],'bad id','A','x'.repeat(33)].map(id=>({...pkg,id})),
    {...pkg,version:2},{...pkg,command:'launch'},{...pkg,skills:[]},
    {...pkg,skills:[...pkg.skills,pkg.skills[0]]},
    child({mode:'Admin'}),child({text:'  '}),child({name:'../file'}),child({approve:true}),
    child({requires:'run'}),child({includes:[null]}),child({requires:['web search']})
  ])assert.throws(()=>R.parsePlugin(JSON.stringify(manifest)),Error,JSON.stringify(manifest))
  assert.throws(()=>R.parsePlugin('{'),SyntaxError)
  const base={name:'base',mode:'Plan',text:'Read.',requires:['mcp:notes']}
  const scope=[base,
    {name:'left',mode:'Plan',text:'Check.',includes:['base']},
    {name:'right',mode:'Agent',text:'Review.',includes:['base']},
    {name:'both',mode:'Plan',text:'Report.',includes:['left','right']}]
  const grants=new Set()
  assert.throws(()=>R.expand('both',scope,grants),/mcp:notes/)
  assert.equal(grants.size,0)
  grants.add('mcp:notes')
  assert.deepEqual(R.expand('both',scope,grants),{mode:'Plan',text:'Read.\n\nCheck.\n\nReview.\n\nReport.'})
  assert.throws(()=>R.expand('both',scope.slice(1),grants),/Missing skill/)
  assert.throws(()=>R.expand('both',[{...base,includes:['both']},...scope.slice(1)],grants),/Circular/)
  assert.throws(()=>R.expand('compare-project',pkg.skills,new Set(['webSearch','read'])),/webRead/)
  assert.throws(()=>R.expand('compare-project',pkg.skills,new Set(['webSearch','webRead'])),/read/)
  const chain=Array.from({length:25},(_,i)=>({name:'step'+i,text:'test',includes:i?['step'+(i-1)]:[]}))
  assert.throws(()=>R.expand('step24',chain,grants),/Too many/)
  assert.throws(()=>R.expand('step2',chain.map(s=>({...s,text:'x'.repeat(4500)})),grants),/too long/)
}

function validators(){
  assert.deepEqual(names(R.live({})),['askUser'])
  assert.deepEqual(names(R.live({desktop:true},[],false)),['askUser'])
  assert.deepEqual(names(R.live({desktop:false},[],true)),['askUser'])
  assert.deepEqual(names(R.live({web:true})),['askUser','webRead','webSearch'])
  assert.deepEqual(names(R.live({},live)),['askUser','mcpCall','mcpList'])
  assert.deepEqual(names(tools),['askUser','desktop','mcpCall','mcpList','webRead','webSearch'])
  for(const raw of [query,list,count,observe,question,
    tool('askUser',{question:'Which branch?'}),tool('webRead',{url:'https://example.org/docs'}),
    tool('desktop',{op:'type',ref:'e7',text:'abc'})]){
    const t=JSON.parse(raw)
    assert.ok(allowed(t.tool,t.args),raw)
    assert.ok(!allowed(t.tool,{...t.args,approved:true}),raw)
  }
  for(const [name,args] of [
    ['webSearch',{query:' '}],['askUser',{question:'Choose',options:Array(6).fill('x')}],
    ['askUser',{question:'Choose',options:['']}],['mcpList',{server:''}],
    ['mcpList',{server:'unconnected'}],['mcpCall',{server:'notes',name:'unknown',arguments:{}}],
    ...['http://example.org','file:///tmp/a','https://','https://?','https://user:password@example.org',
        'https://@example.org','https://example.org:0','https://example.org:65536']
      .map(url=>['webRead',{url}]),
    ...[undefined,null,[],1,{text:'x'.repeat(10001)}].map(value=>['mcpCall',{server:'notes',name:'count',arguments:value}]),
    ['desktop',{op:'press',ref:['e1']}],['desktop',{op:'observe',ref:'e1'}],
    ['desktop',{op:'press',ref:'e1',text:'x'}],['desktop',{op:'type',ref:'e1'}]
  ])assert.ok(!allowed(name,args),JSON.stringify([name,args]).slice(0,100))
}

function simulation(replies,options={}){
  const contexts=[],actions=[],progress=[]
  const {respond=()=>({ok:true}),...settings}=options
  const result=run({
    mode:'Agent',folder:'Example',abilities:tools,history:[{role:'user',content:'Review the release notes.'}],
    check(){},onProgress:e=>progress.push(e),
    async chat(context){
      // Take a snapshot before the steering callback appends any new turns.
      contexts.push(context.slice())
      assert.ok(replies.length,'Unexpected model call')
      const reply=replies.shift()
      return typeof reply==='function'?reply():reply
    },
    async perform(name,args){actions.push({name,args});return respond(name,args)},
    ...settings
  })
  return {result,contexts,actions,progress}
}

async function permissions(){
  assert.equal(names(R.live({desktop:true},[],true,true)).includes('windowText'),true)
  assert(!names(R.live({desktop:true},[],false,true)).includes('windowText'))
  const preview=simulation(['I will inspect the controls.',observe,tool('desktop',{op:'press',ref:'e1'}),'Done.'],{folder:'',
    respond:(name,args)=>({mode:'dry-run',executed:false,practice:true,op:args.op})})
  const notice=await preview.result
  assert.match(notice,/Dry run/)
  assert.match(notice,/Practice pad/)
  assert.equal(preview.actions.length,2)
  const chat=simulation([count],{mode:'Chat'})
  assert.equal(await chat.result,count)
  assert.deepEqual(chat.actions,[])
  assert.doesNotMatch(chat.contexts[0][0].content,/askUser|webRead|mcpCall|desktop/)
  for(const [request,options] of [
    [query,{abilities:R.live({})}],[list,{abilities:R.live({})}],
    [count,{mode:'Plan'}],[observe,{mode:'Plan'}],[tool('read',{path:'a.md'}),{folder:''}],
    [tool('propose',{path:'a.md',content:'edited'}),{mode:'Plan'}]
  ]){
    const t=simulation([request],options)
    await assert.rejects(t.result,/unavailable/)
    assert.deepEqual(t.actions,[])
  }
  const plan=simulation([query,list,'Reviewed.'],{mode:'Plan',folder:''})
  assert.equal(await plan.result,'Reviewed.')
  assert.deepEqual(plan.actions.map(a=>a.name),['webSearch','mcpList'])
  assert.doesNotMatch(plan.contexts[0][0].content,/mcpCall|desktop/)
  assert.match(plan.contexts[0][0].content,/notes.*count/)
  const invalid=simulation([tool('webSearch',{query:'a',approved:true})],{mode:'Plan'})
  await assert.rejects(invalid.result,/Invalid tool arguments/)
  assert.deepEqual(invalid.actions,[])
  const connected=simulation([list,count,'Two.'],{folder:''})
  assert.equal(await connected.result,'Two.')
  assert.deepEqual(connected.actions.map(a=>a.name),['mcpList','mcpCall'])
}

async function interaction(){
  let answer
  const pending=new Promise(resolve=>{answer=resolve})
  let asked
  const waiting=new Promise(resolve=>{asked=resolve})
  const t=simulation([question,'PC selected.'],{respond(){asked();return pending}})
  await Promise.race([waiting,t.result.then(()=>assert.fail('Finished before asking'))])
  assert.equal(t.contexts.length,1)
  answer({answer:'PC'})
  assert.equal(await t.result,'PC selected.')
  assert.deepEqual(t.contexts[1].at(-1),{role:'user',content:'My answer to your clarification: PC'})
  for(const request of [question,query,count,observe]){
    const declined=simulation([request],{respond:()=>({rejected:true})})
    assert.match(await declined.result,/Skipped/)
    assert.equal(declined.contexts.length,1)
  }
  for(const interrupted of [false,true]){
    let update=''
    const redirected=simulation([()=>{
      update='Use the new branch.'
      if(interrupted)throw Error('Interrupted')
      return count
    },list,'Ready.'],{takeSteering(){const text=update;update='';return text}})
    assert.equal(await redirected.result,'Ready.')
    assert.deepEqual(redirected.actions.map(a=>a.name),['mcpList'])
    assert.ok(redirected.contexts[1].at(-1).content.endsWith('Use the new branch.'))
    assert.equal(redirected.contexts[2].filter(t=>t.content.endsWith('Use the new branch.')).length,1)
    assert.ok(!redirected.contexts[2].some(t=>t.content===count))
    assert.equal(redirected.progress.at(-1).calls,3)
  }
  for(const when of ['reply','question']){
    let stopped=false
    const cancel=simulation([()=>{stopped=when==='reply';return stopped?count:question}],{
      respond(){stopped=true;return {answer:'PC'}},
      check(){if(stopped)throw Error('Stopped')}
    })
    await assert.rejects(cancel.result,/Stopped/)
    assert.deepEqual(cancel.actions.map(a=>a.name),when==='reply'?[]:['askUser'])
    assert.equal(cancel.contexts.length,1)
  }
}

async function failures(){
  const failed={isError:true,content:'Server offline'}
  const repeated=simulation([count,count],{respond:()=>failed})
  await assert.rejects(repeated.result,/repeated/)
  assert.equal(repeated.actions.length,1)
  assert.match(repeated.contexts[1].at(-1).content,/"isError":true/)
  for(const folder of ['Example','']){
    const premature=simulation([count,'Everything succeeded.'],{folder,respond:()=>failed})
    await assert.rejects(premature.result,/failed.*mcpCall.*notes.*count/)
    assert.ok(!premature.progress.some(p=>p.phase==='done'))
    const plan=simulation([list,'Complete.'],{mode:'Plan',folder,respond(){throw Error('Discovery failed')}})
    await assert.rejects(plan.result,/failed.*mcpList.*notes/)
  }
  const servers=[{id:'notes',tools:[{name:'count'},{name:'echo'}]},{id:'other',tools:[{name:'count'}]}]
  const options={abilities:R.live({web:true},servers),respond(name,args){
    if(name==='mcpCall'&&args.server==='notes'&&args.name==='count'&&args.arguments.text==='One two')return failed
    return {isError:false,content:'OK'}
  }}
  const otherTool=tool('mcpCall',{server:'notes',name:'echo',arguments:{}})
  const otherServer=tool('mcpCall',{server:'other',name:'count',arguments:{}})
  const unresolved=simulation([count,query,otherTool,otherServer,tool('finish',{summary:'Done'})],options)
  await assert.rejects(unresolved.result,/failed.*mcpCall.*notes.*count/)
  const prior=unresolved.progress.at(-1)
  assert.deepEqual(prior.failedAbilities,['mcpCall / notes / count'])
  const resumed=simulation([list,'Done.'],{...options,prior})
  await assert.rejects(resumed.result,/failed.*mcpCall.*notes.*count/)
  const corrected=tool('mcpCall',{server:'notes',name:'count',arguments:{text:'Three'}})
  for(const [replies,checkpoint] of [[[count,corrected,'Done.'],null],[[corrected,'Done.'],prior]]){
    const success=simulation(replies,{...options,prior:checkpoint})
    assert.equal(await success.result,'Done.')
    assert.equal(success.progress.at(-1).failedAbilities,undefined)
  }
  const recovery=simulation([query,tool('webSearch',{query:'Changelog'}),'Found sources.'],{respond(name,args){
    if(args.query==='Release notes')throw Error('Browser unavailable')
    return {text:'Local fixture'}
  }})
  assert.equal(await recovery.result,'Found sources.')
  assert.match(recovery.contexts[1].at(-1).content,/Browser unavailable/)
  const bounded=simulation([observe,observe,observe],{limit:2})
  await assert.rejects(bounded.result,/step limit/)
  assert.equal(bounded.actions.length,2)
}

async function test(){
  registry()
  validators()
  await permissions()
  await interaction()
  await failures()
  console.log('PASS ability packages, dependencies, tool permissions, questions, steering, cancellation and failures')
}
// A forgotten resolve in the clarification path must fail CI instead of letting
// Node exit successfully while an unanswered Promise is still outstanding.
const watchdog=setTimeout(()=>{throw Error('Agent did not finish the offline simulation')},5000)
test().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>clearTimeout(watchdog))
