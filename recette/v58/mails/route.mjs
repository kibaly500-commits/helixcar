import {templates,renderMail} from './catalogue.mjs';
const roleMap={'Client':['client'],'Partenaire':['partenaire'],'HelixCar':['admin'],'Prospect ou client':['prospect','client'],'Titulaire du compte':['client','partenaire'],'Client ou partenaire':['client','partenaire'],'Partenaire éligible':['partenaire'],'Partenaire affecté':['partenaire'],'Client ou partenaire concerné':['client','partenaire'],'Auteur concerné':['client','partenaire'],'Parrain':['parrain'],'Filleul':['filleul']};
const specialized={auth_activation:'auth',auth_reset:'auth',auth_change_email:'auth',quote:'devis',quote_revised:'devis',partner_approved:'partenaire',storage_access:'stockage',client_contract_copy:'contract',partner_contract_copy:'contract'};
const rules={
 penalty_mission_decided:['applicableContractVerified','penaltyDecisionRecorded','decisionMotivated','proofVerified','contestAvailable','notAlreadyNotifiedWithdrawal','recipientAuthorized'],
 penalty_plan_proposed:['debtFinalUncontested','scheduleProposed','recipientAuthorized'],
 penalty_plan_confirmed:['debtFinalUncontested','scheduleAccepted','scheduleFrozen','paymentMethodVerified','recipientAuthorized'],
 penalty_mandate_required:['debtFinalUncontested','scheduleAccepted','sepaChosen','providerEligible','secureMandateLinkVerified','recipientAuthorized'],
 penalty_debit_notice:['debtFinalUncontested','scheduleAccepted','mandateActive','noticeWindowVerified','amountDateFrozen','noDuplicateCollection','recipientAuthorized'],
 penalty_receipt:['paymentConfirmed','allocationCommitted','recipientAuthorized'],
 penalty_debit_failed:['paymentFailureConfirmed','allocationReconciled','recipientAuthorized'],
 penalty_payment_reversed:['paymentReversalConfirmed','allocationReconciled','recipientAuthorized'],
 penalty_settled:['balanceZeroVerified','futureOrdersCleared','noPendingPayment','recipientAuthorized'],

 auth_activation:['authRequestCommitted'],auth_reset:['authRequestCommitted'],auth_change_email:['authRequestCommitted'],
 account_welcome:['verifiedAccount','noRequest'],request_client:['requestCommitted'],request_admin:['requestCommitted'],callback_client:['callbackCommitted'],callback_admin:['callbackCommitted'],
 info_client:['infoRequestCommitted'],info_received_admin:['infoSubmitted'],info_correction_client:['correctionCommitted'],
 quote:['frozenQuote','quoteSendAuthorized'],quote_revised:['frozenQuote','quoteSendAuthorized','newVersion'],
 client_contract_available:['contractApproved','contractFrozen','separateContractNoticeRequired','quoteSendAuthorized'],client_contract_copy:['contractApproved','contractAcceptanceVerified','copyFrozen'],partner_contract_invite:['contractApproved','contractFrozen','partnerApproved','secureLinkAuthorized'],partner_contract_copy:['contractApproved','contractSignatureVerified','copyFrozen'],quote_accepted:['quoteAccepted'],quote_expired:['quoteExpired'],
 payment_client:['paymentConfirmed'],payment_admin:['paymentConfirmed'],payment_failed:['paymentFailedConfirmed'],invoice_client:['invoiceIssued'],refund_client:['refundConfirmed'],
 application_partner:['applicationCommitted'],application_admin:['applicationCommitted'],application_missing:['applicationCorrectionCommitted'],partner_approved:['partnerApproved','secureLinkAuthorized'],partner_waitlisted:['applicationWaitlisted','capacityFull','retentionAuthorized','communicationAuthorized'],
 opportunity:['offerActive','partnerQualified','recipientAuthorized'],mission_assigned_partner:['assignmentConfirmed','recipientAuthorized'],mission_assigned_client:['assignmentConfirmed','paymentConfirmed'],mission_assigned_admin:['assignmentConfirmed'],
 mission_reminder:['appointmentConfirmed','appointmentActive','recipientAuthorized','reminder24Due','applicableContractVerified','vehicleService'],mission_reminder_48:['appointmentConfirmed','appointmentActive','recipientAuthorized','reminder48Due','applicableContractVerified','cancellationDeadlineVerified','vehicleService'],mission_reminder_24_neutral:['appointmentConfirmed','appointmentActive','recipientAuthorized','reminder24Due'],mission_reminder_3h:['appointmentConfirmed','appointmentActive','recipientAuthorized','reminder3hDue'],mission_reminder_30m:['appointmentConfirmed','appointmentActive','recipientAuthorized','reminder30mDue'],mission_reminder_immediate:['appointmentConfirmed','appointmentActive','recipientAuthorized','immediateReminderDue','notIncludedInAssignmentMail'],cleaning_partner_reminder:['appointmentConfirmed','appointmentActive','recipientAuthorized','cleaningService','adaptiveReminderDue'],staffing_partner_reminder:['appointmentConfirmed','appointmentActive','recipientAuthorized','staffingService','adaptiveReminderDue'],storage_client_reminder:['quoteAccepted','paymentConfirmed','customerHandover','pointConfirmed','appointmentActive','adaptiveReminderDue'],convoyage_mileage_reminder:['appointmentConfirmed','appointmentActive','recipientAuthorized','vehicleService','applicableContractVerified','mileageRuleApproved'],client_appointment_reminder:['appointmentConfirmed','appointmentActive','recipientAuthorized'],
 storage_access:['quoteAccepted','paymentConfirmed','customerHandover','pointConfirmed'],
 vehicle_depart:['legDepartConfirmed','vehicleService'],vehicle_arrival:['legArrivalConfirmed','vehicleService'],return_depart:['returnDepartConfirmed','returnRequired'],return_arrival:['returnArrivalConfirmed','returnRequired'],
 onsite_start:['onsiteService','onsiteStarted'],onsite_finish:['onsiteService','onsiteFinished'],mission_closed_client:['finalValidated','clientDocumentsAuthorized'],mission_closed_partner:['finalValidated','recipientAuthorized'],mission_control_admin:['missionFinished','controlRequired'],
 mission_changed:['changeCommitted','recipientAuthorized'],mission_cancelled_client:['cancellationCommitted','recipientAuthorized'],mission_cancelled_partner:['cancellationCommitted','recipientAuthorized'],convoyage_cancelled_compensation:['cancellationCommitted','vehicleService','helixcarOrClientInitiated','cancellationWindowVerified','applicableContractVerified','billingCreditPrepared'],convoyage_withdrawal_proof:['withdrawalCommitted','vehicleService','lateCancellationVerified','proofRequired','applicableContractVerified'],convoyage_withdrawal_admin:['withdrawalCommitted','vehicleService','lateCancellationVerified','reviewRequired'],convoyage_proof_accepted:['proofAccepted','decisionCommitted','recipientAuthorized'],convoyage_proof_rejected:['proofRejected','decisionCommitted','contractPenaltyApproved','penaltyDecisionRecorded','contestAvailable'],convoyage_offset_recorded:['debtFinalUncontested','contractOffsetApproved','billingStatementRecorded','recipientAuthorized'],mission_delay_admin:['delayConfirmed','unresolved'],
 document_request:['documentRequested','recipientAuthorized'],document_received:['documentSubmitted'],document_correction:['documentCorrectionCommitted','recipientAuthorized'],document_validated:['documentValidated','recipientAuthorized'],
 billing_partner:['finalValidated','billingAuthorized','recipientAuthorized'],partner_invoice_admin:['partnerInvoiceSubmitted'],partner_invoice_correction:['partnerInvoiceCorrection','recipientAuthorized'],partner_invoice_approved:['partnerInvoiceApproved','recipientAuthorized'],partner_payment_confirmed:['partnerPaymentConfirmed','recipientAuthorized'],
 referral_invite:['referralVerified','invitationAuthorized','referralEngineActive'],referral_sponsor:['referralCommitted','referralEngineActive'],referral_reward:['rewardCredited','paymentConfirmed','finalValidated','referralEngineActive'],
 loyalty_threshold:['thresholdAcquired','creditConfirmed'],review_request:['finalValidated','reviewInviteNotSent','reviewContactAuthorized'],mail_admin_alert:['mailAnomalyConfirmed','secondaryChannelAuthorized']
};
export const mailRules=rules;
// Server-only adapter; callers MUST derive this evidence from committed records,
// never from a browser payload. No arbitrary send endpoint.
export function planMail(templateId,event,config){
 const t=templates.find(x=>x.id===templateId);if(!t||!rules[templateId])throw Error('UNKNOWN_EVENT');
 if(event.recipientRole&&!roleMap[t.destinataire]?.includes(event.recipientRole))throw Error('RECIPIENT_ROLE_NOT_ALLOWED');
 if(!event.recipientRole||!event.recipient||!event.entityId||!event.eventId||!event.reference)throw Error('EVENT_INCOMPLETE');
 if(!rules[templateId].every(name=>event.proof?.[name]===true))throw Error('BUSINESS_GATE');
 if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(event.recipient))throw Error('INVALID_RECIPIENT');
 if(config.mode!=='recipe'&&config.mode!=='production')throw Error('CONFIG_MODE');
 if(config.mode==='recipe'&&!config.allowedRecipients.includes(event.recipient))throw Error('RECIPE_RECIPIENT_BLOCKED');
 if(config.mode==='production'&&!config.enabledTemplates.includes(templateId))throw Error('TEMPLATE_NOT_ENABLED');
 if(templateId==='convoyage_cancelled_compensation'&&!['40 %','80 %'].includes(event.variables?.taux))throw Error('INVALID_RATE');
 let route=specialized[templateId]||'resend';
 // Existing specialized transports retain their own fresh token/snapshot/attachment logic.
 const payload=route==='resend'?{from:config.sender,to:[event.recipient],...renderMail(templateId,{...event.variables,ref:event.reference,allowedHosts:config.allowedHosts,test:config.mode==='recipe'})}:null;
 if(payload&&config.mode==='recipe')payload.subject='[TEST] '+payload.subject;
 const intent={eventKey:[templateId,event.eventId,event.recipientRole].join('/'),templateId,reference:event.reference,entityId:event.entityId,recipientRole:event.recipientRole,recipient:event.recipient,route,payload,exclusiveTransport:config.exclusiveTemplates.includes(templateId),validUntil:event.validUntil??null};
 return intent;
}
