// Canonical reasons recorded with the administrator's decision, not arbitrary e-mail text.
const reasons=Object.freeze({
 insuffisant:'Les éléments transmis ne permettent pas de justifier votre annulation tardive au regard de votre contrat.',
 incomplet:'Le document transmis est incomplet ou illisible et ne permet pas de vérifier le motif de votre annulation.',
 date:'Le justificatif transmis ne permet pas d’établir un empêchement à la date ou à l’heure de la mission.',
 autre:'Le motif précis de la décision est consultable dans votre espace partenaire.'
});
export function refusalMessage(code) {
 if(!Object.hasOwn(reasons,code))throw new Error('INVALID_REFUSAL_REASON');
 return reasons[code];
}
export function prepareRefusalDecision({reasonCode,detail=''}) {
 const message=refusalMessage(reasonCode);
 if(typeof detail!=='string'||detail.length>2000||(reasonCode==='autre'&&!detail.trim()))throw new Error('REFUSAL_DETAIL_REQUIRED');
 return Object.freeze({reasonCode,detail:detail.trim(),message});
}

