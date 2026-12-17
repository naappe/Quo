import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const read=file=>fs.readFileSync(file,'utf8');

test('supplied mockup owns final Quo renderer',()=>{
  const index=read('index.html');
  assert.doesNotMatch(index,/quo-dashboard-v83\.js/);
  assert.doesNotMatch(index,/quo-professional-v108\.js/);
  assert.match(index,/quo-mockup-v110\.js\?v=112/);
  assert.ok(index.lastIndexOf('quo-mockup-v110.js')>index.lastIndexOf('quo-theme-v107.js'),'final renderer must load after legacy UI modules');
});

test('final renderer restores White Saffron branding after legacy runtime binds',()=>{
  const js=read('quo-mockup-v110.js');
  const css=read('quo-mockup-v110.css');
  assert.match(js,/function syncBrand\(\)/);
  assert.match(js,/mark\.innerHTML='<img src="\.\/assets\/white-saffron-logo\.svg" alt="White Saffron logo">'/);
  assert.match(js,/const previousBind=bindDynamic/);
  assert.doesNotMatch(css,/\.side-brand \.mark img\{display:none!important\}/);
});

test('v110 matches supplied mockup shell and views',()=>{
  const js=read('quo-mockup-v110.js');
  const css=read('quo-mockup-v110.css');
  for(const token of ['Dashboard','Documents','Quotations','Payment Requests','Invoices','Customers','Payments']) assert.match(js,new RegExp(token));
  for(const token of ['--sidebar-w:240px','--accent:#f59a1b','--coral:#e8553d','--info:#0e8f8a','--palm:#12372f','--bg:#fff8ee','@media (max-width: 768px)']) assert.ok(css.includes(token),`missing ${token}`);
  assert.match(css,/\.quo-login-card[\s\S]*var\(--surface\)/);
  assert.match(css,/#quoLoginButton[\s\S]*var\(--accent\)/);
});

test('final renderer reasserts Payments after legacy render wrappers finish',()=>{
  const js=read('quo-mockup-v110.js');
  assert.match(js,/function syncCurrentViewLabels\(\)/);
  assert.match(js,/S\.view==='documents'&&S\.filter==='receipt'/);
  assert.match(js,/title\.textContent='Payments'/);
  assert.match(js,/const previousRender=render/);
  assert.match(js,/render=function\(\)\{[\s\S]*previousRender\.apply\(this,arguments\)[\s\S]*syncFinalShell\(\)/);
});
test('document list sorts by displayed issue date, not edits, without mutating records',()=>{
  const docs=[
    {id:'old-edited',document_type:'quotation',creation_date:'2026-09-23',updated_at:'2026-12-17',created_at:'2026-09-23',document_number:'QT-2026-0006'},
    {id:'newer',document_type:'quotation',creation_date:'2026-10-01',created_at:'2026-10-01',document_number:'QT-2026-0007'},
    {id:'latest',document_type:'quotation',creation_date:'2026-12-17',created_at:'2026-12-17',document_number:'QT-2026-0008'},
    {id:'same-day',document_type:'quotation',creation_date:'2026-10-01',created_at:'2026-10-02',document_number:'QT-2026-0009'},
    {id:'undated',document_type:'quotation',creation_date:null,document_number:'QT-2026-0010'}
  ];
  const state={docs,loading:true,view:'documents',filter:'quotation',search:'',settings:{currency:'MVR'}};
  const context={S:state,CFG:{},document:{documentElement:{classList:{add(){}}},getElementById:()=>({}),querySelector:()=>null},
    render(){},bindDynamic(){},setTimeout(){},calc:()=>({total:0,balance:0}),esc:v=>String(v??''),money:v=>String(v),dateShort:v=>v};
  // Return null for unrelated controls, but let the mockup find its existing stylesheet.
  context.document.getElementById=id=>id==='quoMockupV110Css'?{}:null;
  vm.runInNewContext(read('quo-mockup-v110.js'),context);
  const order=html=>[...html.matchAll(/data-open="([^"]+)"/g)].map(m=>m[1]);
  assert.deepEqual(order(context.renderDocuments()),['latest','same-day','newer','old-edited','undated']);
  assert.deepEqual(docs.map(d=>d.id),['old-edited','newer','latest','same-day','undated']);
  state.search='QT-2026-0007';
  assert.deepEqual(order(context.renderDocuments()),['newer']);
});
