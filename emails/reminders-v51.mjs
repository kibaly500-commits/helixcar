// Planification en heures calendaires (temps écoulé), pas jours ouvrés.
// Ce module est testé hors réseau et ne planifie pas à lui seul un envoi.
const H=3600000, M=60000;
const parse=(v)=>{if(typeof v!=='string'||!/(Z|[+-]\d\d:\d\d)$/.test(v))throw Error('DATE_AVEC_FUSEAU_REQUISE');const n=Date.parse(v);if(!Number.isFinite(n))throw Error('DATE_INVALIDE');return n;};
const iso=n=>new Date(n).toISOString();
const dayFmt=new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',day:'numeric',month:'long',year:'numeric'});
const dateFmt=new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',dateStyle:'long',timeStyle:'short'});
const calendarParts=new Intl.DateTimeFormat('en-CA',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit'});
const dayNum=n=>{const parts=Object.fromEntries(calendarParts.formatToParts(n).filter(p=>p.type!=='literal').map(p=>[p.type,+p.value]));return Date.UTC(parts.year,parts.month-1,parts.day)/86400000};
export function planPartnerReminders(mission){
 if(!mission.id||!mission.assignmentId||!Number.isInteger(mission.scheduleVersion)||mission.scheduleVersion<1)throw Error('IDENTIFIANTS_REQUIS');
 if(!mission.active||!mission.confirmed||mission.cancelled||mission.started)return [];
 const accepted=parse(mission.acceptedAt),start=parse(mission.startsAt);
 const lead=start-accepted;if(lead<=0)return [];
 const cancellationDeadline=mission.cancellationDeadline?parse(mission.cancellationDeadline):null;
 if(cancellationDeadline!==null&&(cancellationDeadline>=start||!mission.applicableContractVerified))throw Error('ECHEANCE_NON_VERIFIEE');
 const make=(key,kind,t,dueProof,deadline=null)=>{
   if(t<accepted||t>=start)throw Error('RAPPEL_HORS_FENETRE');
   const moment=dayNum(start)-dayNum(t)===1?'demain':'le '+dayFmt.format(start);
   return {id:mission.id,assignmentId:mission.assignmentId,scheduleVersion:mission.scheduleVersion,key:mission.id+'/'+mission.assignmentId+'/'+mission.scheduleVersion+'/'+key,templateId:kind,dueAt:iso(t),notAfter:iso(Math.min(t+10*M,start)),proof:dueProof,moment,reference:mission.reference,appointmentLabel:dateFmt.format(start),cancellationDeadlineLabel:deadline===null?null:dateFmt.format(deadline)};
 };
 // H48 with the contractual deadline only if the latter is verified and
 // still exactly the remaining H24 window. Otherwise don't promise free withdrawal.
 const result=[];
 if(lead>=48*H&&mission.applicableContractVerified&&cancellationDeadline===start-24*H)
  result.push(make('h48','mission_reminder_48',start-48*H,'reminder48Due',cancellationDeadline));
 if(lead>=24*H){
  // If signed terms/verified deadline not yet in place, keep a neutral reminder.
  result.push(make('h24',mission.applicableContractVerified&&cancellationDeadline===start-24*H?'mission_reminder':'mission_reminder_24_neutral',start-24*H,'reminder24Due'));
 }else if(lead>=3*H)result.push(make('h3','mission_reminder_3h',start-3*H,'reminder3hDue'));
 else if(lead>=30*M)result.push(make('m30','mission_reminder_30m',start-30*M,'reminder30mDue'));
 else if(!mission.assignmentMailIncludesImminentReminder)result.push(make('immediate','mission_reminder_immediate',accepted,'immediateReminderDue'));
 return result;
}
// At time of dispatch re-read the real appointment/assignment/version and
// current status. No stale message after a reschedule, cancellation or start.
export function reminderStillDue(reminder,mission,now){
 const at=parse(now);
 if(!mission.active||!mission.confirmed||mission.cancelled||mission.started||mission.id!==reminder.id||mission.assignmentId!==reminder.assignmentId||mission.scheduleVersion!==reminder.scheduleVersion)return false;
 return at>=parse(reminder.dueAt)&&at<=parse(reminder.notAfter)&&at<parse(mission.startsAt)&&planPartnerReminders(mission).some(x=>x.key===reminder.key&&x.templateId===reminder.templateId&&x.dueAt===reminder.dueAt&&x.cancellationDeadlineLabel===reminder.cancellationDeadlineLabel);
}
