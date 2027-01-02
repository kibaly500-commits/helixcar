// Façade destinée AU HARNAIS LOCAL. Ne pas importer dans le dashboard de production.
export function creeAdaptateurAnnulation(client, {recette = false} = {}) {
  if (recette !== true) throw new Error('Annulations V57 non activées');
  const rpc = async (nom, params) => {
    const { data, error } = await client.rpc('hc_annulation_recette_'+nom, params);
    if(error) throw Error(error.message);
    return data;
  };
  return Object.freeze({
    demande: ({mission,demande,initiateur,motif=null,preuve=null}) => rpc('demande',{p_mission:mission,p_demande:demande,p_initiateur:initiateur,p_motif:motif,p_preuve:preuve}),
    decision: ({dossier,accepte,motif=null,precision=null}) => rpc('decide',{p_dossier:dossier,p_accepte:accepte,p_motif:motif,p_precision:precision}),
    finalise: dossier => rpc('finalise',{p_dossier:dossier}),
    lire: dossier => rpc('lire',{p_dossier:dossier}),
    conteste: (dossier,motif) => rpc('conteste',{p_dossier:dossier,p_motif:motif})
  });
}
