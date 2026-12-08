/* Condições múltiplas de pagamento — Vértice Gestão */
(function(){
'use strict';
const rates=[0,4.15,6.49,7.19,7.99,8.69,9.49,9.99,10.99,11.99,12.49,13.35,13.39,16.39,17.05,17.73,18.44,19.17,19.94,20.74,21.57,22.43];
const money=v=>Number(v||0).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const css=document.createElement('style');
css.textContent='.pay-options{margin:16px 0;padding:14px;border:1px solid #c4a45e;border-radius:12px;background:#fbfaf7}.pay-option{display:grid;grid-template-columns:minmax(0,1.3fr) minmax(90px,.7fr) auto;gap:8px;align-items:end;padding:10px 0;border-bottom:1px solid #e7e0d2}.pay-option:last-child{border-bottom:0}.pay-option label{font-size:12px}.pay-option select,.pay-option input{width:100%;min-width:0}.pay-preview{grid-column:1/-1;background:#fff;border:1px solid #e9e1d1;border-radius:9px;padding:12px}.pay-installment{font-size:25px;font-weight:800;line-height:1.15;color:#25231e}.pay-total{font-size:12px;color:#777;margin-top:4px}.pay-cash{font-size:22px;font-weight:800}.pay-add{margin-top:10px}@media(max-width:520px){.pay-option{grid-template-columns:1fr 1fr}.pay-option .pay-remove{grid-column:1/-1;justify-self:end}}';
document.head.appendChild(css);
let activeQuoteId=null, originalOpen=window.openQuote, originalPrint=window.printQuote;
function currentBase(){
 if(window.Q?.avista)return Number(window.Q.avista);
 const text=document.querySelector('#commercialQuoteTotal')?.innerText||'';
 const m=text.match(/R\$\s*([\d.]+,\d{2})/);return m?Number(m[1].replace(/\./g,'').replace(',','.')):0;
}
function optionRow(x={}){
 const type=x.tipo==='parcelado'?'parcelado':'avista';
 return '<div class="pay-option"><label>Condição<select class="pay-type"><option value="avista" '+(type==='avista'?'selected':'')+'>À vista (Pix / transferência)</option><option value="parcelado" '+(type==='parcelado'?'selected':'')+'>Cartão parcelado</option></select></label><label class="pay-count-wrap" style="'+(type==='parcelado'?'':'display:none')+'">Parcelas<input class="pay-count" type="number" min="2" max="21" step="1" value="'+Math.max(2,Math.min(21,Number(x.parcelas)||12))+'"></label><button type="button" class="btn small danger pay-remove">Remover</button><div class="pay-preview"></div></div>';
}
function collect(){
 return [...document.querySelectorAll('#paymentOptionsList .pay-option')].map(r=>({tipo:r.querySelector('.pay-type').value,parcelas:r.querySelector('.pay-type').value==='parcelado'?Math.max(2,Math.min(21,Number(r.querySelector('.pay-count').value)||2)):1})).filter((x,i,a)=>x.tipo==='avista'||x.parcelas>1);
}
function refresh(){
 const base=currentBase();
 document.querySelectorAll('#paymentOptionsList .pay-option').forEach(r=>{
  const type=r.querySelector('.pay-type').value, count=Math.max(2,Math.min(21,Number(r.querySelector('.pay-count').value)||2));
  r.querySelector('.pay-count-wrap').style.display=type==='parcelado'?'':'none';
  const rate=type==='parcelado'?(rates[count]||0):0, total=type==='parcelado'?base/(1-rate/100):base, installment=total/count;
  r.querySelector('.pay-preview').innerHTML=type==='parcelado'
   ?'<small>Valor por mês</small><div class="pay-installment">'+count+'x de '+money(installment)+'</div><div class="pay-total">Total no cartão: '+money(total)+' · taxa '+rate.toFixed(2).replace('.',',')+'%</div>'
   :'<small>Pagamento à vista</small><div class="pay-cash">'+money(base)+'</div>';
 });
}
function add(x){const list=document.querySelector('#paymentOptionsList');if(!list)return;list.insertAdjacentHTML('beforeend',optionRow(x));const row=list.lastElementChild;row.querySelector('.pay-type').onchange=()=>refresh();row.querySelector('.pay-count').oninput=refresh;row.querySelector('.pay-remove').onclick=()=>{row.remove();refresh()};refresh()}
function attach(o,id){
 activeQuoteId=id||null;
 if(document.querySelector('#paymentOptions'))return;
 const anchor=document.querySelector('#qsum')||document.querySelector('#commercialQuoteTotal')||document.querySelector('#modalBody .section-title:last-of-type');
 if(!anchor)return;
 const box=document.createElement('section');box.id='paymentOptions';box.className='pay-options';
 box.innerHTML='<h4 style="margin:0 0 5px">Condições de pagamento para apresentar ao cliente</h4><p class="muted" style="margin:0 0 10px">Adicione as formas que o cliente poderá escolher. O valor à vista permanece igual; no parcelado, a parcela ganha destaque e o total aparece discretamente abaixo.</p><div id="paymentOptionsList"></div><button type="button" class="btn pay-add" id="addPaymentOption">+ Adicionar condição de pagamento</button>';
 anchor.parentNode.insertBefore(box,anchor.nextSibling);
 document.querySelector('#addPaymentOption').onclick=()=>add({tipo:'parcelado',parcelas:12});
 const saved=o?.detalhes_calculo?.opcoes_pagamento;
 if(Array.isArray(saved)&&saved.length)saved.forEach(add);
 else if(o?.forma_pagamento==='Parcelado')add({tipo:'parcelado',parcelas:o.numero_parcelas||12});
 else {add({tipo:'avista'});add({tipo:'parcelado',parcelas:12})}
 const recalc=()=>setTimeout(refresh,0);
 ['qmont','qfrete','qop','qmargem','qdepreciacaoPct','qparc'].forEach(id=>document.getElementById(id)?.addEventListener('input',recalc));
 document.querySelector('#saveModal')?.addEventListener('click',()=>{},true);
}
async function persistOptions(id){
 const options=collect();if(!options.length)return;
 const {data,error}=await sb.from('orcamentos').select('detalhes_calculo').eq('id',id).single();
 if(error)throw error;
 const details={...(data?.detalhes_calculo||{}),opcoes_pagamento:options};
 const {error:saveError}=await sb.from('orcamentos').update({detalhes_calculo:details}).eq('id',id);
 if(saveError)throw saveError;
}
window.openQuote=async function(leadId=null,id=null){
 const result=await originalOpen(leadId,id);
 const o=(window.C?.orcamentos||[]).find(x=>Number(x.id)===Number(id))||{};
 attach(o,id);
 const btn=document.querySelector('#saveModal');
 if(btn&&!btn.dataset.paymentWrapped){
  const previous=btn.onclick;
  btn.onclick=async function(e){
   const options=collect();
   await previous?.call(this,e);
   if(!options.length)return;
   let target=id;
   if(!target){
    const rows=window.C?.orcamentos||[];
    const name=document.querySelector('#qn')?.value?.trim();
    const project=[...document.querySelectorAll('.q-project-name')].map(x=>x.value.trim()).filter(Boolean).join(' + ');
    const match=rows.filter(x=>x.cliente_nome===name&&x.projeto===project).sort((a,b)=>Number(b.id)-Number(a.id))[0];
    target=match?.id;
   }
   if(target){try{await persistOptions(target)}catch(err){console.error('Falha ao salvar condições de pagamento',err);alert('O orçamento foi salvo, mas não foi possível registrar as condições extras de pagamento: '+(err.message||err))}}
  };
  btn.dataset.paymentWrapped='1';
 }
 return result;
};
window.printQuote=async function(id){
 const {data:o,error}=await sb.from('orcamentos').select('*').eq('id',id).single();
 if(error||!o)return originalPrint(id);
 const options=o.detalhes_calculo?.opcoes_pagamento;
 if(!Array.isArray(options)||!options.length)return originalPrint(id);
 const {data:projects}=await sb.from('orcamento_projetos').select('*').eq('orcamento_id',id).order('ordem');
 const base=Number(o.valor_antes_parcelamento||o.preco_final||0);
 const payHtml=options.map(x=>{
  if(x.tipo==='parcelado'){const n=Math.max(2,Math.min(21,Number(x.parcelas)||2)),rate=rates[n]||0,total=base/(1-rate/100);return '<div class="pay"><small>NO CARTÃO DE CRÉDITO</small><div class="installment">'+n+'x de '+money(total/n)+'</div><div class="sub">Total parcelado: '+money(total)+'</div></div>'}
  return '<div class="pay"><small>À VISTA · PIX / TRANSFERÊNCIA</small><div class="cash">'+money(base)+'</div></div>';
 }).join('');
 const projectHtml=(projects||[]).map((p,i)=>'<div class="project"><b>'+(i+1)+'. '+esc(p.nome)+'</b><p>'+esc(p.descricao_cliente||'')+'</p></div>').join('')||'<b>'+esc(o.projeto||'Móvel planejado')+'</b>';
 const w=window.open('','_blank');if(!w)return alert('Permita a abertura de janelas para imprimir o orçamento.');
 w.document.write('<!doctype html><html><head><meta charset="utf-8"><title>Orçamento #'+o.id+'</title><style>body{font-family:Arial;color:#24231f;max-width:820px;margin:32px auto;padding:0 18px;font-size:14px}.head{display:flex;justify-content:space-between;border-bottom:3px solid #b48a35;padding-bottom:16px}.brand{font:28px Georgia;letter-spacing:3px}.gold{color:#9b752b}.box{border:1px solid #ddd;padding:14px;margin:16px 0}.project{padding:9px 0;border-bottom:1px solid #eee}.project p{margin:5px 0}.payments{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px;margin:20px 0}.pay{border:1px solid #d8c79f;border-radius:10px;padding:16px}.pay small,.sub{color:#777}.installment{font-size:27px;font-weight:800;margin:7px 0}.cash{font-size:24px;font-weight:800;margin:7px 0}.sub{font-size:12px}.terms{font-size:12px;line-height:1.7}@media(max-width:600px){.payments{grid-template-columns:1fr}}@media print{button{display:none}}</style></head><body><div class="head"><div><div class="brand">VÉRTICE</div><div class="gold">MARCENARIA</div></div><div><b>ORÇAMENTO #'+o.id+'</b><br>'+new Date(o.data_criacao||Date.now()).toLocaleDateString('pt-BR')+'</div></div><div class="box"><b>Cliente:</b> '+esc(o.cliente_nome||'')+'<br><b>Telefone:</b> '+esc(o.cliente_telefone||'')+'<br><b>E-mail:</b> '+esc(o.cliente_email||'')+'</div><h2>Projeto</h2>'+projectHtml+'<h2>Condições de pagamento</h2><div class="payments">'+payHtml+'</div><div class="terms"><b>Prazo de entrega:</b> '+(o.prazo_entrega_dias?o.prazo_entrega_dias+' dias':'A combinar')+'<br><b>Validade:</b> '+(o.validade_dias||15)+' dias'+(o.observacoes_cliente?'<br><br><b>Observações:</b><br>'+esc(o.observacoes_cliente):'')+'</div><p style="margin-top:50px">_________________________________________<br>Cliente / aceite</p><button onclick="print()">Imprimir / Salvar PDF</button></body></html>');
 w.document.close();
};
})();
