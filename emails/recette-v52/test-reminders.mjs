import {planPartnerReminders,reminderStillDue} from '../reminders-v52.mjs';import assert from 'node:assert/strict';
const m={typeMission:'convoyage',id:'M1',assignmentId:'A1',reference:'HC-QA',scheduleVersion:1,active:true,confirmed:true,acceptedAt:'2027-01-07T07:30:00Z',startsAt:'2027-01-11T07:30:00Z',applicableContractVerified:true,cancellationDeadline:'2027-01-10T07:30:00Z'};
let r=planPartnerReminders(m);assert.deepEqual(r.map(x=>[x.templateId,x.dueAt]),[['mission_reminder_48','2027-01-09T07:30:00.000Z'],['mission_reminder','2027-01-10T07:30:00.000Z']]);assert.equal(r[1].moment,'demain');assert(reminderStillDue(r[0],m,'2027-01-09T07:32:00Z'));assert(!reminderStillDue(r[0],m,'2027-01-09T07:41:00Z'));assert(!reminderStillDue(r[0],{...m,cancelled:true},'2027-01-09T07:32:00Z'));assert(!reminderStillDue(r[0],{...m,scheduleVersion:2},'2027-01-09T07:32:00Z'));assert.notEqual(planPartnerReminders({...m,assignmentId:'A2'})[0].key,r[0].key);
assert.equal(planPartnerReminders({...m,acceptedAt:'2027-01-11T03:30:00Z'})[0].dueAt,'2027-01-11T04:30:00.000Z');
assert.equal(planPartnerReminders({...m,acceptedAt:'2027-01-11T06:30:00Z'})[0].dueAt,'2027-01-11T07:00:00.000Z');
assert.equal(planPartnerReminders({...m,acceptedAt:'2027-01-11T07:15:00Z'})[0].templateId,'mission_reminder_immediate');
assert.equal(planPartnerReminders({...m,acceptedAt:'2027-01-11T07:15:00Z',assignmentMailIncludesImminentReminder:true}).length,0);
assert.deepEqual(planPartnerReminders({...m,applicableContractVerified:false,cancellationDeadline:null}).map(x=>x.templateId),['mission_reminder_24_neutral']);
assert.throws(()=>planPartnerReminders({...m,startsAt:'2027-01-11T08:30:00'}),/DATE_AVEC_FUSEAU_REQUISE/);
const dst=planPartnerReminders({...m,acceptedAt:'2027-03-24T05:30:00Z',startsAt:'2027-03-28T06:30:00Z',cancellationDeadline:'2027-03-27T06:30:00Z'});assert.equal(dst[0].dueAt,'2027-03-26T06:30:00.000Z');
assert.equal(planPartnerReminders({...m,acceptedAt:'2027-01-10T00:00:00Z'}).length,1);assert.equal(planPartnerReminders({...m,active:false}).length,0);assert.equal(planPartnerReminders({...m,startsAt:'2027-01-01T10:00:00Z',cancellationDeadline:null}).length,0);
console.log('PASS H48/H24 week-end calendaires, H3/H30/immédiat, DST, version, annulation, non-duplication, contrat neutre.');

for(const typeMission of ['nettoyage','professionnel']){
 const other={...m,typeMission,applicableContractVerified:false,cancellationDeadline:null};
 const planned=planPartnerReminders(other);assert.equal(planned.length,1);assert.equal(planned[0].templateId,typeMission==='nettoyage'?'cleaning_partner_reminder':'staffing_partner_reminder');assert.equal(planned[0].moment,'demain');assert(!planned.some(x=>x.templateId==='mission_reminder_48'));
 const late=planPartnerReminders({...other,acceptedAt:'2027-01-11T03:30:00Z'});assert.equal(late[0].moment,'dans trois heures');
}
assert.throws(()=>planPartnerReminders({...m,typeMission:'stockage'}),/METIER_NON_PRIS_EN_CHARGE/);
console.log('PASS rappel dédié nettoyage et renfort, pas de pénalité convoyage hors métier.');
const {planStorageClientReminder}=await import('./reminders.mjs');
const storage={id:'RDV1',scheduleVersion:1,active:true,confirmed:true,quoteAccepted:true,paymentConfirmed:true,pointConfirmed:true,handoverAction:'recuperation',point:'12 rue de l’Université, 93160 Noisy-le-Grand',confirmedAt:'2027-01-07T07:30:00Z',startsAt:'2027-01-11T07:30:00Z'};
assert.equal(planStorageClientReminder(storage)[0].handoverLabel,'Récupération du véhicule');
assert.equal(planStorageClientReminder({...storage,handoverAction:'depot'})[0].handoverLabel,'Dépôt du véhicule');
assert.equal(planStorageClientReminder({...storage,paymentConfirmed:false}).length,0);
assert.equal(planStorageClientReminder({...storage,handoverAction:'helixcar'}).length,0);
assert.notEqual(planStorageClientReminder(storage)[0].key,planStorageClientReminder({...storage,handoverAction:'depot'})[0].key);
console.log('PASS rappel stockage client, point de remise seulement après paiement et rendez-vous client confirmé.');
