'use strict';
const {discover}=require('./credit-card-manager');
const {paymentDate}=require('./liability-manager');
function attachPlan(card,item){
  if(item.removed||item.archived||(item.originCardId&&item.originCardId!==card.id)||
     (item.linkedBillId&&card.sourceBillId&&item.linkedBillId!==card.sourceBillId))
    throw Error('Choose an active liability without a conflicting bill or card link.');
  const history=[...(card.history||[]),...(item.history||[])];
  return {...item,originCardId:card.id,fixedPaymentPlan:true,includeInBonus:false,
    linkedBillId:item.linkedBillId||card.sourceBillId||'',
    balance:item.balance??card.balance??null,apr:item.apr??card.apr??null,
    balanceAsOf:item.balance==null?card.balanceAsOf:item.balanceAsOf,
    history:[...new Map(history.map(h=>[JSON.stringify(h),h])).values()].sort((a,b)=>String(a.date).localeCompare(String(b.date)))};
}
function migratePaymentPlans(deps,date=new Date().toLocaleDateString('en-CA',{timeZone:'America/New_York'}),move=null){
  const cards=deps.readCards(),liabilities=deps.readLiabilities();
  const discovered=discover(deps.readBills(),cards,date,{legacyPaymentPlans:!cards.paymentPlansSeparated});
  const items=(liabilities.items||[]).slice();let added=0,changed=!cards.paymentPlansSeparated;
  let updated=false,review=null;
  // One-time household conversion. Never infer a second plan from an ambiguous name.
  if(!move && deps.convertStrata && !cards.strataReviewed){
    review="needs review";
    const matches=row=>!row.removed&&!row.archived&&/\bstrata\b/i.test(row.name||'');
    const targets=items.filter(matches),sources=discovered.filter(matches);
    if(targets.length===1 && sources.length<=1){
      const item=targets[0],card=sources[0];
      if(item.includeInBonus==null){items[items.indexOf(item)]={...item,includeInBonus:false};updated=true;}
      if(!card)review="liability only";
      if(card && (!item.originCardId||item.originCardId===card.id) &&
         (!item.linkedBillId||!card.sourceBillId||item.linkedBillId===card.sourceBillId) &&
         !items.some(i=>i.id!==item.id&&(i.originCardId===card.id||(card.sourceBillId&&i.linkedBillId===card.sourceBillId)))){
        move={id:card.id,target:item.id};
        review="linked existing liability";
      }
    }
    changed=true;
  }
  if(move){
    const card=discovered.find(c=>c.id===move.id&&!c.removed&&!c.archived);
    if(!card)throw Error('Refresh and choose an active card.');
    const target=items.find(i=>i.id===move.target);
    if(move.target&&!target)throw Error('Refresh and select an existing liability.');
    if(items.some(i=>i!==target&&(i.originCardId===card.id||
      (card.sourceBillId&&i.linkedBillId===card.sourceBillId)||
      (!target&&i.name.trim().toLowerCase()===card.name.trim().toLowerCase()))))
      throw Error('This card already has a matching liability. Select it to avoid a duplicate.');
    if(target){items[items.indexOf(target)]=attachPlan(card,target);updated=true;}
    card.paymentPlan=true;
    changed=true;
  }
  const nextCards=discovered.map(card=>{
    if(!card.paymentPlan)return card;
    const id='payment-plan-'+card.id;
    const existing=items.find(i=>i.originCardId===card.id||i.id===id);
    if(!existing){
      const due=Math.max(1,Math.min(31,Number(card.dueDay)||Number(date.slice(8))));
      let first=paymentDate(date.slice(0,7)+'-'+String(due).padStart(2,'0'),0);if(first<date)first=paymentDate(date.slice(0,7)+'-'+String(due).padStart(2,'0'),1);
      items.push({id,originCardId:card.id,fixedPaymentPlan:true,name:card.name,category:'Fixed payment plan',balance:card.balance??null,apr:card.apr??null,payment:card.payment>0?card.payment:null,monthlyCharge:0,balanceAsOf:card.balanceAsOf||date,firstDate:first,linkedBillId:card.sourceBillId||'',archived:!!card.archived,removed:!!card.removed,removedAt:card.removedAt||null,history:structuredClone(card.history||[])});added++;
    }
    if(card.movedToLiabilityId!==(existing?.id||id))changed=true;
    return {...card,movedToLiabilityId:existing?.id||id};
  });
  // Write the destination first. A retry finds originCardId and never overwrites edits.
  if(added||updated)deps.writeLiabilities({...liabilities,items,revision:Number(liabilities.revision||0)+1});
  if(changed)deps.writeCards({...cards,...(deps.convertStrata?{strataReviewed:true}:{}),cards:nextCards,paymentPlansSeparated:true,revision:Number(cards.revision||0)+1});
  if(review)deps.onReview?.(review);
  return {added};
}
module.exports={migratePaymentPlans};
