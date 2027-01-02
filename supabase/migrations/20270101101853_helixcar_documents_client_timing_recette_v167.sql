create function private.hc_documents_client_depart_v167(p_snapshot jsonb) returns jsonb
language plpgsql stable set search_path='' as $$
declare v jsonb; tr jsonb; h text; d text; instant timestamptz; premier timestamptz; positions jsonb:='[]'; vus jsonb:='[]'; pos text;
begin
 if p_snapshot->>'type_service' is distinct from 'convoyage' then return jsonb_build_object('code','HORS_CONVOYAGE');end if;
 if jsonb_typeof(p_snapshot->'vehicules') is distinct from 'array' or jsonb_array_length(p_snapshot->'vehicules')=0 then return jsonb_build_object('code','VEHICULES_A_VERIFIER');end if;
 for v in select value from jsonb_array_elements(p_snapshot->'vehicules') loop
  tr:=v->'trajet';pos:=v->>'position';
  if coalesce(pos,'')!~'^[1-9][0-9]*$' or vus @> jsonb_build_array(pos) then return jsonb_build_object('code','VEHICULES_A_VERIFIER');end if;
  vus:=vus||jsonb_build_array(pos);
  if tr->>'mode_transport'='plateau' then continue;end if;
  if tr->>'mode_transport' is distinct from 'standard' then return jsonb_build_object('code','MODE_A_VERIFIER');end if;
  d:=tr->>'date_prise_en_charge';h:=tr->>'horaire_prise_en_charge';
  if coalesce(d,'')!~'^\d{4}-\d{2}-\d{2}$' or coalesce(h,'')!~'^([01]\d|2[0-3]):[0-5]\d( (–|-) ([01]\d|2[0-3]):[0-5]\d)?$' then return jsonb_build_object('code','HORAIRES_A_VERIFIER');end if;
  begin
   instant:=(d::date+left(h,5)::time) at time zone 'Europe/Paris';
  exception when datetime_field_overflow or invalid_datetime_format then return jsonb_build_object('code','HORAIRES_A_VERIFIER');end;
  if to_char(instant at time zone 'Europe/Paris','YYYY-MM-DD HH24:MI')<>d||' '||left(h,5) then return jsonb_build_object('code','HORAIRES_A_VERIFIER');end if;
  positions:=positions||jsonb_build_array(pos);premier:=case when premier is null then instant else least(premier,instant) end;
 end loop;
 if premier is null then return jsonb_build_object('code','HORS_CONDUITE');end if;
 return jsonb_build_object('code','OK','premier_depart',premier,'positions',positions);
end $$;
revoke all on function private.hc_documents_client_depart_v167(jsonb) from public,anon,authenticated;
create function private.hc_documents_client_timing_v165(p_depart timestamptz,p_demande timestamptz,p_now timestamptz) returns jsonb
language plpgsql immutable set search_path='' as $$
declare limite timestamptz; rappel timestamptz; urgent boolean;
begin
 if p_depart is null or p_demande is null or p_now is null or p_demande>p_now then return jsonb_build_object('code','HORAIRES_A_VERIFIER');end if;
 if p_depart<=p_now then return jsonb_build_object('code','DEPART_PASSE','rappel_du',false);end if;
 limite:=p_depart-interval '48 hours';urgent:=p_demande>=limite;
 rappel:=case when urgent then null else least(p_demande+interval '24 hours',limite-interval '2 hours') end;
 -- Aucun doublon immédiatement après la demande et aucun rappel après le départ.
 if rappel<p_demande+interval '2 hours' or rappel>=p_depart then rappel:=null;end if;
 return jsonb_build_object('code','OK','date_limite',limite,'urgent',urgent,'date_limite_passee',p_now>=limite,'alerte_admin',p_now>=limite or rappel is null,'rappel_prevu',rappel,'rappel_du',rappel is not null and p_now>=rappel and p_now<limite);
end $$;
revoke all on function private.hc_documents_client_timing_v165(timestamptz,timestamptz,timestamptz) from public,anon,authenticated;
