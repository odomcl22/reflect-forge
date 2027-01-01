// Freefall's instant-command pattern, implemented against a reviewed set
// of named controls. No arbitrary key chords, screen points or shell input.
(function(root){
  'use strict'
  function parse(raw){
    if(typeof raw!=='string'||raw.length>1400||/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(raw))return null
    const parts=raw.trim().split(/(?:,\s*|\s+)(?:and\s+)?then\s+/i)
    if(parts.length===1)return single(raw)
    if(parts.length>6)return null
    const steps=parts.map(single)
    if(steps.some(s=>!s||s.op==='observe'||s.op==='stop'))return null
    return {op:'sequence',steps}
  }
  function single(raw){
    if(typeof raw!=='string'||raw.length>1400||/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(raw))return null
    const text=raw.trim().replace(/^please\s+/i,'')
    if(/^(?:inspect|observe|show controls|inspect controls)[.!]?$/i.test(text))return {op:'observe'}
    if(/^(?:stop|disconnect|stop computer use)[.!]?$/i.test(text))return {op:'stop'}
    const action=text.match(/^(click|press|focus)\s+(.+?)\.?$/i)
    const insert=text.match(/^type\s+(.+?)\s+into\s+(.+?)\.?$/i)
    const scroll=text.match(/^scroll (up|down)(?: (?:in|on) (.+?))?\.?$/i)
    if(!action&&!insert&&!scroll)return null
    const op=action?(/^focus$/i.test(action[1])?'focus':'press'):insert?'type':/^up$/i.test(scroll[1])?'scrollUp':'scrollDown'
    const target=(action||insert||scroll)[2]?.trim()
    if(!target&&scroll)return {op}
    if(!target||target.length>96||/[;|&\n]|\b(and then|then|and|or|after|before|followed by)\b/i.test(target))return null
    const result=/^e[1-9]\d{0,19}$/.test(target)?{op,ref:target}:{op,label:target}
    if(insert){
      const payload=insert[1].trim()
      if(!payload||new TextEncoder().encode(payload).length>1024)return null
      result.text=payload
    }
    return result
  }
  function resolve(command,controls){
    if(command?.op==='sequence'){
      const {steps}=command
      if(Object.keys(command).length!==2||!Array.isArray(steps)||steps.length<2||steps.length>6||
        steps.some(s=>!s||!['focus','type','press','scrollUp','scrollDown'].includes(s.op)))throw Error('Choose two to six control actions.')
      const result=[]
      for(const step of steps){
        const previous=result.at(-1)
        // "Type" becomes available on an unfocused field only after the
        // preceding focus step. The host checks the live field again.
        const available=previous?.op==='focus'&&step.op==='type' ?
          controls.map(c=>c.ref===previous.ref?{...c,actions:[...c.actions,'type']}:c):controls
        result.push(resolve(step,available))
      }
      return {op:'sequence',steps:result}
    }
    const {op,ref,label,text}=command
    const fields=Object.keys(command)
    if((op==='observe'||op==='stop')&&fields.length===1)return command
    const scroll=op==='scrollUp'||op==='scrollDown'
    const implicit=scroll&&fields.length===1
    const addresses=['ref','label'].filter(k=>Object.hasOwn(command,k))
    if((!scroll&&!['type','press','focus'].includes(op))||(!implicit&&
        (addresses.length!==1||typeof command[addresses[0]]!=='string'||!command[addresses[0]].trim()||
         fields.length!==(op==='type'?3:2)))||
       op==='type'&&(typeof text!=='string'||!text.trim()))throw Error('Choose one named control and a supported action.')
    const candidates=controls.filter(c=>implicit?c.actions.includes(op):ref?c.ref===ref:
      c.label?.toLowerCase()===label.toLowerCase())
    if(candidates.length!==1)throw Error(candidates.length?'Several controls match. Use the control ID.':'Inspect controls and choose an available label or ID.')
    if(!candidates[0].actions.includes(op))throw Error('This action is unavailable for that control.')
    return {op,ref:candidates[0].ref,...(op==='type'?{text}:{})}
  }
  const api={parse,resolve}
  root.ComputerCommands=api
  if(typeof module!=='undefined'&&module.exports)module.exports=api
})(globalThis)
