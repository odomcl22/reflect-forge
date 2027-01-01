'use strict'
// The same one-use approval covers the native public research workflow. The
// model configuration travels only over the local app bridge, never as a query.
const ForgeFares=(()=>{
  const research=text=>/^\/(?:research|browse)(?:\s|$)/i.test(text)
  const matches=text=>research(text)||/^\/fare(?:\s|$)/i.test(text)||
    (mode==='Agent'&&/\betihad\b/i.test(text)&&/\b(?:cheapest|lowest|compare|find|search)\b/i.test(text)&&/\b(?:fares?|flights?|round.trip)\b/i.test(text)&&/\b20\d\d\b/.test(text))
  const fields=['kind','model','endpoint','key','file','adapter']
  const client=()=>Object.fromEntries(fields.map(k=>[k,typeof config?.[k]==='string'?config[k]:'']))
  const allowed=()=>ForgeAbilities.serialize().settings.web===true
  // Keep only the public status labels emitted by the native search. Never
  // derive a step from page text, model output, input fields or the request.
  const clean=line=>line.replace(/[\p{Cc}\p{Cf}\p{Cs}]+/gu,' ').replace(/\s+/g,' ').trim()
  function stageRecorder({goal,config}){
    const query=goal.replace(/^\/(?:research|browse|fare)\s+/i,'').replace(/^https:\/\/\S+\s+/i,'')
    const privateValues=[goal,query,config.key,config.endpoint,config.file,config.adapter].map(clean).filter(Boolean)
    const sensitive=/https?:\/\/|file:\/\/|\/(?:Users|home)\/|\S@\S|\b(?:authorization|bearer|password|cookie|secret|api[ _-]?key|token)\b|\b(?:sk-|ghp_|github_pat_)[\w-]{8,}/i
    return raw=>{
      if(typeof raw!=='string'||raw.length>1024)return ''
      const line=clean(raw)
      if(sensitive.test(line)||privateValues.some(value=>line.includes(value)))return ''
      return line
    }
  }
  function appendStage(stages,line){
    if(!line)return false
    const chars=Array.from(line)
    if(chars.length>240)line=chars.slice(0,239).join('')+'…'
    if(stages.at(-1)===line)return false
    if(stages.length===64)stages.shift()
    stages.push(line)
    return true
  }
  function history(stages){
    return {stages:stages.slice(),detail:stages.join('\n')}
  }
  function sources(data){
    const rows=Array.isArray(data.sources)?data.sources:[data]
    const unique=new Map()
    for(const row of rows){
      if(!row||typeof row.url!=='string'||row.isError||row.redirected)continue
      for(const source of ForgeActivity.collect('webRead',row))unique.set(source.url,source)
      if(unique.size===12)break
    }
    return [...unique.values()]
  }
  window.fareStatus=(id,line)=>{
    if(!active||active.cancelled||active.fare!==id||!active.fareStage)return
    if(!appendStage(active.stages,active.fareStage(line)))return
    status=active.stages.at(-1);render(sticky)
  }
  async function run(goal,files){
    const general=research(goal),browse=/^\/browse(?:\s|$)/i.test(goal)
    if(!allowed())throw Error('Enable Web search in Abilities to use public research.')
    if(files.length)throw Error('Remove attachments before checking public sources.')
    if(mode!=='Agent'||!config?.model)throw Error('Choose a model in Agent mode to use public research.')
    const request={goal,engine:ForgeAbilities.engine(),config:client(),mode,webEnabled:true,id:id()}
    if(general&&request.engine!=='auto')throw Error('Choose Automatic under Research browser in Abilities for public research.')
    active.fare=request.id
    active.stages=[]
    const stage=active.fareStage=stageRecorder(request)
    let token,started=false
    try{
      const review=await rpc('fareReview',request)
      token=review.token
      check()
      const note=browse?'Forge checks the page again after each action. Stop ends the visit.':general?'The selected model receives your topic and excerpts from public pages.':
        'Forge can inspect flight details and acknowledge Basic restrictions to see the total. It stops before entering passenger information or making a reservation.'
      const body='<pre dir="auto">'+esc(review.detail)+'</pre><p>'+note+'</p>'
      if(!await reviewCard(browse?'Explore public pages?':general?'Research this topic?':'Check Etihad fares?',body,browse?'Explore pages':general?'Research topic':'Compare fares')){
        session.events.push({type:'info',text:general?'Research skipped.':'Fare search skipped.'})
        return
      }
      check()
      const current=client()
      if(!allowed()||ForgeAbilities.engine()!==request.engine||fields.some(k=>current[k]!==request.config[k])||mode!==request.mode)
        throw Error('The browser or model changed. Review the request again.')
      status='Preparing private browser…';render()
      started=true
      const data=await rpc('fareRun',{...request,token})
      if(active?.fare===request.id)active.clock?.record(data.modelTiming,data.readinessMS)
      check()
      if(typeof data?.text!=='string'||!data.text.trim())throw Error('No readable result was returned.')
      const refs=sources(data)
      const failed=!!(data.isError||data.fail||data.failed||data.status==='failed')
      const partial=data.partial===true||data.status==='partial'
      const complete=!failed&&!partial&&!data.scheduleOnly&&refs.length>0
      const verified=(general?data.researched===true:data.verified===true)&&complete
      const result=failed?'Research incomplete':general?(verified?'Reviewed public sources':'Partial research'):
        data.scheduleOnly?'Schedule only':partial?'Partial comparison':verified?'Compared Etihad flights':'Flight listings only'
      const events=[]
      if(Array.isArray(data.events))for(const line of data.events.slice(-256))appendStage(events,stage(line))
      session.events.push({type:'tool',kind:'webRead',incomplete:!verified,verified,verification:verified?(general?'read':'fare'):null,fail:failed,text:[result,data.engine].filter(Boolean).join(' · '),
        ...history(events.length?events:active.stages),sources:refs})
      session.events.push({type:'assistant',text:data.text,model:request.config.model,agent:true})
    }catch(e){
      if(started)session.events.push({type:'tool',kind:'webRead',incomplete:true,text:general?'Public research incomplete':'Etihad fare check incomplete',...history(active.stages),verified:false,fail:true})
      if(active.cancelled)session.events.push({type:'info',text:general?'Stopped public research.':'Stopped the fare comparison.'})
      else{
        const message=e.message||String(e)
        const safe=stage(message)||'Check the selected provider in Models.'
        session.events.push({type:'assistant',incomplete:true,text:general?'**Research incomplete.** '+safe:'**No verified fare.** '+safe+'\n\nNothing was booked.',model:request.config.model,agent:true})
      }
    }finally{
      if(active?.fare===request.id){delete active.fare;delete active.fareStage}
      if(token)await rpc('fareDismiss',{token}).catch(()=>{})
    }
  }
  return {matches,run}
})()
