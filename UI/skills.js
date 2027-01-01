// Personal skills expand to visible, editable prompts. Project files never
// register skills or grant access. Mode restrictions still apply after expansion.
let skills=[]
function library(){
  show('Skills','<p class="help">Save reusable coding prompts here. Choose one to put its instructions in the composer, or use its slash command.</p>'+
    '<label>Built in</label>'+Object.entries(templates).map(([key,[mode,text]])=>row('skillBuiltin','agent','/'+key+' · '+mode,text,key)).join('')+
    '<label>Personal</label>'+skills.map(s=>'<div class="row">'+row('skillUse','plan','/'+s.name+' · '+s.mode,s.text,s.name)+btn('skillEdit','edit','','',s.name)+'</div>').join('')+
    '<div class="actions">'+btn('skillEdit','plus','New skill','primary')+'</div>')
}
function skillEditor(key){
  const s=skills.find(item=>item.name===key)
  show(s?'Edit skill':'New skill','<label for="skillName">Slash command</label><input class="field" id="skillName" maxlength="32" placeholder="debug" value="'+esc(s?.name)+'">'+
    '<label for="skillMode">Mode</label><select class="field" id="skillMode">'+Object.keys(modes).map(m=>'<option '+(m===(s?.mode||'Plan')?'selected':'')+'>'+m+'</option>').join('')+'</select>'+
    '<label for="skillText">Instructions</label><textarea id="skillText" maxlength="5000" class="field" rows="6" placeholder="Reproduce the problem, isolate the cause, and suggest the smallest fix…">'+esc(s?.text)+'</textarea>'+
    '<div class="status error" id="skillError"></div><div class="actions">'+(s?btn('skillRemove','trash','Delete','',key):'')+'<div class="spacer"></div>'+btn('skills','','Back')+btn('skillSave','','Save skill','primary',key)+'</div>')
  $('#skillName').focus()
}
function writeSkill(key){
  const name=$('#skillName').value.trim().toLowerCase().replace(/^\//,'')
  const text=$('#skillText').value.trim()
  let problem=''
  if(!/^[a-z][a-z0-9-]{0,31}$/.test(name))problem='Start with a letter. Use letters, digits and hyphens.'
  else if(['files','terminal','models','new','skills','abilities','repair',...Object.keys(templates)].includes(name)||ForgeAbilities.allSkills(true).some(s=>s.name===name&&s.name!==key))problem='That command is already in use.'
  else if(!text)problem='Add instructions for this skill.'
  if(problem){$('#skillError').textContent=problem;return}
  skills=skills.filter(s=>s.name!==key)
  skills.unshift({name,text,mode:$('#skillMode').value})
  save();library()
}
