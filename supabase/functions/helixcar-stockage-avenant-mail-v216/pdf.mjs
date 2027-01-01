import {validateDocument} from './worker.mjs';
const clean=s=>String(s??'').replace(/[\u202f\u00a0]/g,' ').replace(/[\u2018\u2019]/g,"'").replace(/[\u2013\u2014]/g,'-').replace(/[^\u0020-\u00ff€]/g,'?');
const fr=d=>d.split('-').reverse().join('/');
const dt=v=>new Intl.DateTimeFormat('fr-FR',{dateStyle:'short',timeStyle:'short',timeZone:'Europe/Paris'}).format(new Date(v));
export async function generateAvenantPdf(s,{PDFDocument,StandardFonts,rgb}){
 validateDocument(s);
 const pdf=await PDFDocument.create(); const page=pdf.addPage([595.28,841.89]); const font=await pdf.embedFont(StandardFonts.Helvetica),bold=await pdf.embedFont(StandardFonts.HelveticaBold);
 const blue=rgb(.13,.29,.52),white=rgb(1,1,1),ink=rgb(.08,.14,.23),light=rgb(.94,.96,.98);
 let y=786;
 const text=(value,size=12,f=font,color=ink,x=44)=>{page.drawText(clean(value),{x,y,size,font:f,color});y-=size+12;};
 const block=(value,size=11)=>{let line='';for(const w of clean(value).split(/\s+/)){const trial=line?line+' '+w:w;if(font.widthOfTextAtSize(trial,size)>500&&line){text(line,size);line=w;}else line=trial;}if(line)text(line,size);};
 page.drawRectangle({x:0,y:782,width:595.28,height:60,color:blue});y=805;text('HELIXCAR  |  SERVICES AUTOMOBILES',18,bold,white);y=744;
 text('DEVIS COMPLÉMENTAIRE - SPÉCIMEN',19,bold,blue);
 text('Prolongation de stockage',15,bold);
 text('Référence : '+s.reference,12,bold);text('Devis initial : '+s.devis_initial);text('Dossier : '+String(s.dossier??'').slice(0,80));
 block('Véhicule : '+String(s.vehicule??'').slice(0,100)+' '+String(s.immatriculation??'').slice(0,20));
 if(s.depot&&s.heure_depot)text('Dépôt inchangé : '+fr(s.depot)+' à '+s.heure_depot);
 text('Récupération initiale : '+fr(s.ancienne)+' à '+s.heure_ancienne);
 text('Récupération souhaitée : '+fr(s.nouvelle)+' à '+s.heure_nouvelle);
 page.drawRectangle({x:38,y:y-10,width:519,height:34,color:light});
 text('Supplément TTC : '+new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(s.montant_centimes/100),16,bold,blue);y-=12;
 text('Valable jusqu’au : '+dt(s.valable_jusqua)+' (Paris)',12,bold);
 text('Conditions',13,bold);block(s.conditions,11);y-=10;
 block('Votre réservation initiale reste inchangée tant que la prolongation n’est pas confirmée.',11);
 block('Scénario de recette - aucun débit réel. Valider uniquement depuis votre espace HelixCar.',11);
 text('Empreinte : '+s.empreinte,9);pdf.setTitle('HelixCar - '+s.reference+' - SPECIMEN');return pdf;
}
