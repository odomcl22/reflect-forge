// Live routines are inert until the native host validates every step,
// pins each window, presents the whole route and obtains a one-use grant.
(function(root){
  'use strict'
  function messages(goal,targets){
    const available=Object.entries(targets).map(([slot,name])=>slot+'='+name).join(', ')
    return [{role:'system',content:'Plan for '+available+'. Output only one command per line. Syntax (replace A with target):\nA type Field:Text\nA press Button\nA focus Field\nA scrollDown\nA scrollUp\nA see Visible text\nA read Label\nread captures one visible word after Label into $value. End every target with see or read. Preserve exact labels. No other actions, explanations or numbering. Use recover only immediately after press: W recover Ready | Outage => Backup. This verifies Ready, or presses Backup once on the exact status Outage and verifies Ready. Max 25 lines.'},
      {role:'user',content:goal}]
  }
  root.LivePlan={messages}
  if(typeof module!=='undefined')module.exports=root.LivePlan
})(globalThis);

// Literal values, control names and checks stay bound to each user clause.
// A small local model can order the clauses without transcribing their fields.
(function(root){
  'use strict'
  function stages(goal,targets){
    const rows=goal.trim().split(/(?:\.\s+|\n+)(?=(?:First |Next |Finally |Then |Lastly )?[Ii]n [ABW] )/i)
    const groups={}
    for(let row of rows){
      const m=row.match(/^(?:(?:first|next|finally|then|lastly) )?in ([abw]) (.+?)\.?$/i)
      if(!m)return null
      const slot=m[1].toUpperCase()
      if(!targets[slot]||groups[slot])return null
      const commands=[]
      for(const phrase of m[2].split(/,\s+(?:then )?|\s+then\s+/i)){
        const type=phrase.match(/^type (.+?) into (.+)$/i)
        const other=phrase.match(/^(press|click|focus|verify|see|recover|read(?: the word after)?) (.+)$/i)
        if(type&&!type[2].includes(':'))commands.push(slot+' type '+type[2]+':'+type[1])
        else if(other)commands.push(slot+' '+({press:'press',click:'press',focus:'focus',recover:'recover',verify:'see',see:'see',read:'read'}[other[1].toLowerCase().split(' ')[0]])+' '+other[2])
        else return null
      }
      groups[slot]=commands
    }
    return rows.length>=2&&Object.keys(targets).length===rows.length?groups:null
  }
  function prepare(goal,targets){
    const groups=stages(goal,targets)
    const keys=Object.keys(targets).sort()
    const fixedOrder=groups&&/(?:^|\.\s+|\n+)(?:first|then|next|finally|lastly) in [abw] /i.test(goal.trim())
    return {groups,fixedOrder,input:groups?[{role:'system',content:'Order the tasks by dependencies and user instructions. Reply only with the target letters separated by spaces. Use each of '+keys.join(', ')+' exactly once. Read before using $value.'},{role:'user',content:goal}]:root.LivePlan.messages(goal,targets)}
  }
  function resolve(spec,response){
    if(!spec.groups)return response
    const order=response.trim().toUpperCase().replace(/\s*(?:,|→|->)\s*/g,' ').split(/\s+/)
    if(order.length!==Object.keys(spec.groups).length||new Set(order).size!==order.length||order.some(slot=>!Object.hasOwn(spec.groups,slot)))throw Error('The model did not return a complete, unique target order. No actions ran.')
    if(spec.fixedOrder&&order.join('')!==Object.keys(spec.groups).join(''))throw Error('The model changed the requested sequence. No actions ran.')
    return order.flatMap(slot=>spec.groups[slot]).join('\n')
  }
  Object.assign(root.LivePlan,{prepare,resolve})
})(globalThis);
