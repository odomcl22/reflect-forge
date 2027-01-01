'use strict'
const a=require('node:assert/strict')
require('../UI/agent.js')
const {symbols,locate,failure,operator,replace}=ForgePythonRepair
const src="def average(x, n):\n    return x * n\n"
a.equal(locate(src,'average').n,2)
a(!locate(src+src,'average'))
a(!locate("def test(n):\n    if n:\n        return n\n    return 7\n",'test'))
a(!locate("def test(n):\n    return (\n      7\n    )",'test'))
a.deepEqual(symbols('from heat.ops import average as avg','self.assertEqual(avg(9,3),3)'),{stem:'heat/ops',name:'average'})
a.deepEqual(symbols('import heat as h','self.assertEqual(h.average(2,1),2)'),{stem:'heat',name:'average'})
a(!symbols('import heat, cold','self.assertEqual(heat.avg(x),cold.avg(x))'))
a(!symbols('from ..other import compute','compute(x)'))
a(!failure('FAIL: test_one\n File "/elsewhere/test_x.py", line 2\nAssertionError: 1 != 2','/here'))
a(!failure('FAIL: test_one\n File "../test_x.py", line 2\nAssertionError: 1 != 2','/here'))
const change=operator("    return x * n")
a.equal(change('/'),'    return x / n')
for(const bad of ['*','/;quit()','1', 'x / n','- 1','/ \n*'])a(!change(bad))
a(!operator('    return a + b * 3'))
a.equal(replace("    return x * n","return x / n"),'    return x / n')
a(!replace('    return x * n','return x\nreturn 2'))
a(!replace('    t = 2','out = 3'))
a.equal(ForgeRepair.runner([{directory:true,name:'tests'},{name:'setup.py'}]),'python3 -B -m unittest discover -s tests -v')
const header='def average(x, n):'
const line='    return x / 60.'
a.equal(locate(src,'average').header,header)
for(const literal of ['60.', '60.0','0.', '.25','3']){
  const original='    return  (x / '+literal+')  # unit'
  const expected=original.replace('/', '*')
  a.equal(operator(original)('*'),expected)
  a.equal(replace(original,'return (x*'+literal+')'),expected)
}
for(const bad of ['x * 60..','(x / 60.', 'x / 60.)','x * n + 1','x ** f(n)','x + obj.n','1e-3'])
  a(!operator('    return '+bad))
for(const echo of ['return x * 60.','*',header+'\n  return x * 60.',
     '\x60\x60\x60python\r\n'+header+'\r\n    return x * 60.\r\n\x60\x60\x60'])
  a.equal(replace(line,echo,header),'    return x * 60.')
for(const echo of ['def average(x, n=0):\n    return x * 60.',
    'def average(x, n):\n    return x * 60.\n    pass',
    'def other(x, n):\n    return x * 60.', header+'\nreturn x * 60.',
    header+'\n    *','return x * 60. / 2', 'return x * 60.\u2028pass',
    'return x * 60. # new comment', 'return x * 60.\rpass','x = x * 60.',
    'return x * y', 'return x * 60.0', 'return f(x) * 60.', 'return 60. * x',
    'return x * 60.; pass','return x * 60.\n\n    return x * 60.'])
  a(!replace(line,echo,header),echo)
const call='    return Pair(a,  b, a)  # inputs'
a.equal(replace(call,'return Pair(b,a,a)'), '    return Pair(b,  a, a)  # inputs')
for(const echo of ['return Triple(b,a,a)','return Pair(a, b, b)','return Pair(a,a)',
    'return Pair(a, f(a), b)','return Pair(a,a,b) or run()', 'return Pair(*a,b,a)'])
  a(!replace(call,echo))
a.equal(replace('    value  = n / 60.', 'value = n*60.'),'    value  = n * 60.')
for(const body of ['    if x: return 0\n    return x / n', '    if x:\n        return x / n',
    '    return (x / n\n        + 1)', '    def inner():\n        return x / n'])
  a(!locate(header+'\n'+body,'average'))
const documented=header+'\n    """\n    :return: average\n    """\n    if not n:\n        n = 1\n    return x * n  # keep'
const target=locate(documented,'average')
a.equal(documented.replace(target.old,replace(target.old,header+'\n    return x / n',target.header)),documented.replace('*','/'))
async function scenario(opt={}){
  const files={'test_report.py':'import heat as h\nself.assertEqual(h.average(9, 3), 3)','heat.py':src}
  let writes=0,tests=0,calls=0
  const answer=await ReflectAgent.run({mode:'Agent',repair:true,goal:'/repair Fix the report.',folder:'lab',base:'/lab',history:[],limit:14,check(){},
    async chat(messages){
      calls++
      a.match(messages[1].content,/average/)
      if(opt.unsafe)return calls===1?'wrong':'return x / n + extra()'
      if(opt.echo)return header+'\n    return x / n'
      return opt.retry?(calls===1?'same':'return x / n'):'/'
    },
    async perform(kind,args){
      if(kind==='list')return {entries:Object.keys(files).map(name=>({name}))}
      if(kind==='read')return {path:args.path,digest:'old',content:files[args.path]}
      if(kind==='propose'){
        a(!opt.unsafe,'Rejected fallback reached edit review')
        a.equal(args.repairInputs['test_report.py'],'old')
        a.equal(args.path,'heat.py')
        a.equal(args.replace,'    return x / n')
        if(opt.stale)return {error:'Input changed'}
        writes++
        return {path:args.path,applied:true,verified:true,digest:'new'}
      }
      a.equal(kind,'run')
      a.equal(args.command,'python3 -B -m unittest discover -v')
      tests++
      const other=opt.vanish&&writes?'test_other':'test_ok'
      const header=other+' (test_report.H) ... ok\ntest_bad (test_report.H) ... '
      const log=writes?'ok':'FAIL\n========\nFAIL: test_bad (test_report.H)\n--------\nTraceback (most recent call last):\n  File "/lab/test_report.py", line 2, in test_bad\n    self.assertEqual(h.average(9, 3), 3)\nAssertionError: 27 != 3'
      return {exitCode:writes?0:1,output:header+log+'\n--------\nRan 2 tests in 0.001s\n\n'+(writes?'OK':'FAILED (failures=1)')}
    }})
  a.equal(writes,1);a.equal(tests,2);a.equal(calls,opt.retry?2:1)
  a.match(answer,/2\/2 tests passed/)
}
;(async()=>{
  await scenario()
  await scenario({retry:true})
  await scenario({echo:true})
  await a.rejects(scenario({unsafe:true}),/did not supply a new single-line fix/)
  await a.rejects(scenario({vanish:true}),/set of tests changed/)
  await a.rejects(scenario({stale:true}),/Input changed/)
  console.log('PASS unittest discovery, imports, safe paths, operator edits, retry, stale input and renamed tests')
})().catch(e=>{console.error(e);process.exitCode=1})
