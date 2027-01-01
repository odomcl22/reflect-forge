"""Build an offline, interactive preview from the same UI files as Reflect Forge."""
from pathlib import Path

root=Path(__file__).resolve().parents[1]
out=root/'build/weather/Weather.html'
def bundle(names):
    return '\n'.join((root/'UI'/name).read_text() for name in names.split())

template="""<!doctype html>
<html lang="en" data-theme="graphite">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Reflect Forge · Weather preview</title>
<style>
__CSS__
html,body{height:100%;min-height:420px}
body{display:flex;flex-direction:column;overflow:auto}
.previewBar,.controls,.switches,.effects{display:flex;align-items:center;flex-wrap:wrap;gap:8px}
.previewBar{justify-content:space-between;gap:12px;padding:12px 24px;background:var(--side);border-bottom:1px solid var(--line)}
.previewBar strong{font-size:18px;letter-spacing:-.5px}.previewBar strong span{color:var(--mint)}
.previewBar small{color:var(--muted);font-size:var(--type-label);margin-left:8px}
.previewBar label{margin:0;display:flex;gap:8px;align-items:center;min-height:32px;cursor:pointer}
.controls{gap:16px}.switches{gap:16px}
.previewBar select{padding:4px 8px;width:auto;min-height:32px}
.previewBar input{width:16px;height:16px;accent-color:var(--accent)}
main.empty#main{padding:32px 0 48px;min-height:0}
#main #composer{box-shadow:0 10px 32px #0001}
#composer #input{width:100%;min-height:72px;resize:none}
#composer .composeBar{justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin:0}
#composer .composeBar button{border:1px solid var(--control);padding:6px 12px;color:var(--soft)}
#composer small{color:var(--muted);font-size:var(--type-label);line-height:1.54}
#main #suggestions{gap:8px;justify-content:center}
#main #suggestions button{min-width:72px;min-height:36px}
#main #suggestions button[aria-pressed=true]{background:var(--mint);border-color:var(--mint);color:var(--ink)}
#main #suggestions button:focus-visible{outline-offset:3px}
#main h1{font-size:clamp(26px,3.25vw,38px);letter-spacing:-1px}
@media(max-width:680px){.previewBar{padding:12px 16px;justify-content:center}#composeWrap{width:calc(100% - 32px)}.controls{justify-content:center}#composer small{flex:1}#main #suggestions button{min-height:44px}#main #suggestions{max-width:360px}}
@media(max-height:560px){#main #landscape{display:none}main.empty#main{padding:16px 0}}
</style></head>
<body>
<div class="previewBar">
  <div><strong>Reflect <span>Forge</span></strong><small>Weather preview</small></div>
  <div class="controls">
    <label>Theme<select class="field" id="theme"><option value="graphite">Graphite</option><option value="paper">Paper</option><option value="ocean">Ocean</option><option value="contrast">High contrast</option></select></label>
    <div class="switches"><label><input type="checkbox" checked id="sky">Background</label><label><input type="checkbox" checked id="move">Animate</label></div>
  </div>
</div>
<main id="main" class="empty">
  <canvas id="weatherSky" aria-hidden="true" width="0" height="0" hidden></canvas>
  <div id="welcome"><canvas id="landscape" width="1650" height="460" aria-hidden="true"></canvas><h1 id="scene">Rain on the water</h1></div>
  <div id="composeWrap">
    <div id="seasonRim" aria-hidden="true" hidden><canvas></canvas></div>
    <div id="composer">
      <textarea id="input" rows="2" aria-label="Local test draft" placeholder="Type or click here to make a splash…"></textarea>
      <div class="composeBar"><small id="note" role="status"></small><button type="button" id="clear">Clear draft</button></div>
    </div>
    <div id="suggestions" role="group" aria-label="Visual effect"></div>
  </div>
</main>
<dialog id="modal"></dialog>
<script>
__JS__
const get=id=>document.getElementById(id)
const scenes={
  rain:['Rain','Rain on the water','Type or click here to make a splash…'],
  wind:['Wind','A breeze through the valley','Type here to send a gust across the field…'],
  winter:['Snow','Snow on the ridge','Watch the snow settle, or type to scatter it…'],
  spring:['Spring','First flowers','Type to stir the blossoms…'],
  summer:['Summer','Sunlit water','Type to ripple the water…'],
  autumn:['Autumn','Leaves in the air','Type to disturb the leaves…'],
  off:['Off','A quiet workspace','Try writing with the effects turned off…']
}
let choice='rain'
paintLandscape()
const engine=ForgeSeasons.mount(()=>Promise.reject(Error('Preview is offline')))
function paint(){
  const theme=get('theme').value
  document.documentElement.dataset.theme=theme
  get('scene').textContent=scenes[choice][1]
  get('input').placeholder=scenes[choice][2]
  get('sky').disabled=!ForgeWeather.effects.includes(choice)||theme==='contrast'
  get('move').disabled=choice==='off'||theme==='contrast'||matchMedia('(prefers-reduced-motion: reduce)').matches
  get('note').textContent=(get('move').disabled&&choice!=='off'?'Still artwork. ':'')+'Offline preview. Nothing is sent or saved.'
  for(const button of get('suggestions').children)button.setAttribute('aria-pressed',String(button.value===choice))
  engine.apply({season:choice,weatherBackdrop:get('sky').checked,seasonMotion:get('move').checked},theme)
}
for(const [value,[name]] of Object.entries(scenes)){
  const b=document.createElement('button')
  b.value=value;b.textContent=name
  b.onclick=()=>{choice=value;paint()}
  get('suggestions').appendChild(b)
}
get('clear').onclick=()=>{get('input').value='';get('input').focus()}
for(const id of ['theme','move','sky'])get(id).addEventListener('change',paint)
matchMedia('(prefers-reduced-motion: reduce)').addEventListener('change',paint)
paint()
</script></body></html>
"""
out.parent.mkdir(parents=True,exist_ok=True)
css=bundle('theme.css appearance.css seasons.css')
js=bundle('art.js seasonWinter.js seasonSpring.js seasonSummer.js seasonAutumn.js weather.js weatherArt.js seasons.js')
assert '</script' not in js.lower()
out.write_text(template.replace('__CSS__',css).replace('__JS__',js))
print(out)
