// Only /feature checkpoints enter this path. A saved record is data, never
// authority to send a prompt, write a file, or run an arbitrary command.
(function(root){
  'use strict'
  const stages={
    planned:'Feature planned.', baseline:'Original tests passed.',
    red:'The new test failed as expected.', green:'The change passed in a temporary copy.',
    applied:'Both files were saved. Final verification is pending.',
    final:'The saved change passed its final tests.'
  }
  const runners=['python3 -B -m unittest discover -v','python3 -B -m unittest discover -s tests -v','node --test']
  const file=s=>typeof s==='string'&&s.length<=240&&/^(?:[A-Za-z0-9_-]+\/){0,7}[A-Za-z0-9_-][A-Za-z0-9_.-]*$/.test(s)&&
    !/(?:^|\/)(?:__proto__|constructor|prototype)(?:\/|$)/.test(s)
  const name=s=>typeof s==='string'&&s.length<=512&&!!s.trim()&&!/[\x00-\x1f\x7f\u2028\u2029\u202a-\u202e\u2066-\u2069]/.test(s)
  const bounded=s=>typeof s==='string'&&!!s.trim()&&s.length<=16384&&!s.includes('\0')&&new TextEncoder().encode(s).length<=16384
  const invalid=()=>{throw Error('Incomplete feature checkpoint. Inspect the project and start a new request.')}
  function capture(raw){
    const {phase,command,plan,inputs,baseline=[],added}=raw||{}
    if(typeof phase!=='string'||!Object.hasOwn(stages,phase)||!runners.includes(command)||!plan||
       !inputs||typeof inputs!=='object'||Array.isArray(inputs))invalid()
    const {source,test}=plan, node=command===runners[2], written=phase==='applied'||phase==='final'
    if(!file(source)||!file(test)||/^(?:.+\/)?(?:test[^/]*|__tests__\/.*)$|(?:^|\/)tests?\/|[._-](?:spec|test)\.[a-z]+$/i.test(source)||
       !(node?/\.[cm]?js$/.test(source):/^(?:[a-zA-Z_]\w*\/)*[a-zA-Z_]\w*\.py$/.test(source)))invalid()
    const key=node?test.match(/^(forge_[a-zA-Z]\w{0,56})\.test\.js$/)?.[1]:
      test.match(/^(?:tests\/)?test_(forge_[a-zA-Z]\w{0,56})\.py$/)?.[1]
    if(!key||test.startsWith('tests/')!==(command===runners[1]))invalid()
    const pairs=Object.entries(inputs)
    if(pairs.length>24||!Object.hasOwn(inputs,source)||Object.hasOwn(inputs,test)!==written||
       !pairs.every(([path,hash])=>file(path)&&typeof hash==='string'&&/^[A-Za-z0-9+/]{43}=$/.test(hash)))invalid()
    if(!Array.isArray(baseline)||baseline.length>512||new Set(baseline).size!==baseline.length||
       !Array.from(baseline).every(name)||baseline.join('\n').length>32768)invalid()
    const data={v:1,phase,command,plan:{source,test},inputs:Object.fromEntries(pairs),baseline:[...baseline]}
    // The host fingerprints the complete disposable project, including
    // original tests never sent to the model. Preserve the receipt verbatim.
    if(Object.hasOwn(plan,'projectDigest')){
      if(typeof plan.projectDigest!=='string'||!/^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$/.test(plan.projectDigest))invalid()
      data.plan.projectDigest=plan.projectDigest
    }
    // A pre-write restart drafts only the original user request. Retain no
    // generated text. Native final verification requires the two reviewed
    // fragments and rejects differences from either committed file.
    if(phase!=='planned'&&!baseline.length)invalid()
    if(written){
      if(!name(added)||baseline.includes(added)||
         !(node?added===key:added.endsWith('.test_'+key)))invalid()
      data.added=added
      if(phase==='applied'){
        if(!bounded(plan.testText)||!bounded(plan.append)||!/^\r?\n/.test(plan.append))invalid()
        data.plan.testText=plan.testText
        data.plan.append=plan.append
      }
    }
    return data
  }

  const busy=new WeakSet(), used=new WeakSet()
  function inspect(cp){
    if(!cp||cp.feature!==true||cp.mode!=='Agent'||cp.version!==1||cp.node!=null)invalid()
    if(cp.inFlight||cp.partial||cp.recovery?.partial)
      throw Error('An action may have run. Inspect both files and the task history. Forge will not replay the action.')
    if(cp.declined)throw Error('This request was skipped. Previous approvals have expired.')
    if(used.has(cp))throw Error('Verification was already requested. Inspect the result before continuing.')
    if(cp.recovery?.v!==1)invalid()
    const record=capture(cp.recovery), {phase,plan}=record
    const paths=cp.stats?.paths
    if(paths!==undefined&&(!Array.isArray(paths)||paths.length&&(
       !['applied','final'].includes(phase)||paths.length!==2||!paths.includes(plan.source)||!paths.includes(plan.test))))
      throw Error('Some changes may already be present. Inspect the files before starting another request.')
    if(phase==='final')return {action:null,text:stages.final,complete:true}
    const route=cp.model?.route
    if(typeof route!=='string'||!route||route.length>16384)invalid()
    const action=phase==='applied'?'verify':'draft'
    const detail=action==='verify'?'Review a test run only. No files will be written.':
      'Recheck the files to draft the original request. Review it before sending.'
    return {action,route,record,text:stages[phase]+' '+detail+' Previous approvals have expired.'}
  }
  function describe(cp){
    try{
      const {action,text,complete}=inspect(cp)
      return {action,text,complete:!!complete}
    }catch(e){return {action:null,text:e.message}}
  }
  // Each await can span a project switch, permission change or cancellation.
  // Reinspect after every boundary. The host remains responsible for the
  // durable inFlight marker and native checks immediately before execution.
  async function resume(cp,io){
    if(io?.userInitiated!==true)throw Error('Choose a recovery action to continue.')
    if(!cp||busy.has(cp))throw Error('Recovery is already in progress.')
    const start=inspect(cp)
    if(!start.action)throw Error(start.text)
    const {record,route,action}=start
    const {command,inputs,plan,baseline,added}=record
    const fingerprint=JSON.stringify(record)
    function guard(){
      if(io.check?.()===false)throw Error('Stopped at your request.')
      const now=io.current()
      if(now?.sameProject!==true)throw Error('Reopen the original project and conversation.')
      if(now.model?.route!==route)throw Error('Restore the original model and its location before continuing.')
      if(now.allowed!==true)throw Error('The project needs editing and command permissions.')
      const latest=inspect(cp)
      if(latest.route!==route||JSON.stringify(latest.record)!==fingerprint)
        throw Error('The task changed. Review the current request.')
    }
    async function recheck(){
      guard()
      for(const [path,digest] of Object.entries(inputs)){
        const file=await io.read(path)
        guard()
        if(!file||file.error||file.path!==path||file.digest!==digest)
          throw Error('A saved input changed or is missing. Inspect '+path+' before continuing.')
      }
      if(action==='draft'){
        if(await io.absent(plan.test)!==true)throw Error('The planned test may already exist. Inspect '+plan.test+' first.')
        guard()
      }
    }
    let requested=false
    busy.add(cp)
    try{
      await recheck()
      guard()
      if(action==='draft')return {action}
      if(await io.approve({command,source:plan.source,test:plan.test,added})!==true)
        throw Error('Verification skipped. No tests were run.')
      await recheck()
      guard()
      // Never fall back to the shell. Workspace.checkFeature accepts only
      // phase final, exact reviewed bytes and the three discovery commands.
      requested=true
      const result=await io.run({command,repairInputs:{...inputs},feature:{phase:'final',...plan}},guard)
      guard()
      if(!result||result.rejected||result.error||result.truncated||result.exitCode!==0||typeof result.output!=='string')
        throw Error('The final test run was not confirmed. Inspect the test output.')
      const parse=command===runners[2]?root.ForgeRepair.nodeTests:root.ForgeUnittest.cases
      const cases=parse(result.output,result.exitCode)
      if(!cases||cases.size!==baseline.length+1||![...baseline,added].every(id=>cases.get(id)===true))
        throw Error('The original passing tests and the new case were not all verified.')
      await recheck()
      guard()
      return {action,passed:cases.size,added}
    }finally{
      if(requested)used.add(cp)
      busy.delete(cp)
    }
  }
  root.ForgeInterruption={capture,describe,resume}
})(globalThis)
