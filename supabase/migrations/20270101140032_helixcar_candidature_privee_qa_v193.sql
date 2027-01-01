-- V193 pilot: private candidate documents, exact user-owned synthetic QA alias only.
CREATE TABLE private.hc_candidature_privee_qa_v193(
 id uuid PRIMARY KEY,
 email text NOT NULL UNIQUE CHECK(email='helixcarpro+qa-private-candidature-v193@gmail.com'),
 secret_hash text NOT NULL CHECK(secret_hash ~ '^[0-9a-f]{64}$'),
 expires_at timestamptz NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 finalized_at timestamptz
);
CREATE TABLE private.hc_candidature_privee_pieces_v193(
 dossier_id uuid NOT NULL REFERENCES private.hc_candidature_privee_qa_v193(id),
 code text NOT NULL CHECK(code IN ('identite','permis','kbis','rcpro')),
 chemin text NOT NULL UNIQUE, sha256 text NOT NULL CHECK(sha256 ~ '^[0-9a-f]{64}$'),
 mime text NOT NULL CHECK(mime IN ('application/pdf','image/jpeg','image/png')),
 taille integer NOT NULL CHECK(taille BETWEEN 1 AND 10485760),
 confirmed_at timestamptz, PRIMARY KEY(dossier_id,code)
);
ALTER TABLE private.hc_candidature_privee_qa_v193 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_candidature_privee_pieces_v193 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_candidature_privee_qa_v193,private.hc_candidature_privee_pieces_v193 FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.hc_candidature_privee_reserver_qa_v193(p_id uuid,p_hash text,p_email text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d private.hc_candidature_privee_qa_v193%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL OR p_id IS NULL OR coalesce(p_hash,'')!~'^[0-9a-f]{64}$' OR p_email IS DISTINCT FROM 'helixcarpro+qa-private-candidature-v193@gmail.com' THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY');END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('candidature-privee-qa-v193',0));
 SELECT * INTO d FROM private.hc_candidature_privee_qa_v193 WHERE email=p_email;
 IF FOUND THEN
  IF d.id<>p_id OR d.secret_hash<>p_hash OR d.expires_at<=clock_timestamp() THEN RETURN jsonb_build_object('ok',false,'code','QA_SCOPE_OCCUPIED');END IF;
  RETURN jsonb_build_object('ok',true,'id',d.id,'finalized',d.finalized_at IS NOT NULL);
 END IF;
 IF EXISTS(SELECT 1 FROM public.convoyeurs WHERE lower(email)=p_email) OR EXISTS(SELECT 1 FROM auth.users WHERE lower(email)=p_email) THEN RETURN jsonb_build_object('ok',false,'code','EMAIL_DEJA_UTILISE');END IF;
 INSERT INTO private.hc_candidature_privee_qa_v193(id,email,secret_hash,expires_at) VALUES(p_id,p_email,p_hash,clock_timestamp()+interval '60 minutes');
 RETURN jsonb_build_object('ok',true,'id',p_id,'finalized',false);
END $$;

CREATE FUNCTION public.hc_candidature_privee_preparer_piece_qa_v193(p_id uuid,p_hash text,p_code text,p_digest text,p_mime text,p_size integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d private.hc_candidature_privee_qa_v193%ROWTYPE; p private.hc_candidature_privee_pieces_v193%ROWTYPE; ext text; path text;
BEGIN
 IF auth.uid() IS NOT NULL OR coalesce(p_hash,'')!~'^[0-9a-f]{64}$' OR coalesce(p_digest,'')!~'^[0-9a-f]{64}$' OR p_code IS NULL OR p_code NOT IN ('identite','permis','kbis','rcpro') OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png') OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 10485760 THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY');END IF;
 SELECT * INTO d FROM private.hc_candidature_privee_qa_v193 WHERE id=p_id AND secret_hash=p_hash AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR d.finalized_at IS NOT NULL THEN RETURN jsonb_build_object('ok',false,'code','INVALID_SCOPE');END IF;
 SELECT * INTO p FROM private.hc_candidature_privee_pieces_v193 WHERE dossier_id=d.id AND code=p_code;
 IF FOUND THEN
   IF (p.sha256,p.mime,p.taille) IS DISTINCT FROM (p_digest,p_mime,p_size) THEN RETURN jsonb_build_object('ok',false,'code','CONFLICT_FILE');END IF;
   RETURN jsonb_build_object('ok',true,'chemin',p.chemin,'confirmed',p.confirmed_at IS NOT NULL);
 END IF;
 ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' ELSE 'png' END;
 path:=d.id::text||'/dossier/'||p_code||'-'||gen_random_uuid()::text||'.'||ext;
 INSERT INTO private.hc_candidature_privee_pieces_v193(dossier_id,code,chemin,sha256,mime,taille) VALUES(d.id,p_code,path,p_digest,p_mime,p_size);
 RETURN jsonb_build_object('ok',true,'chemin',path,'confirmed',false);
END $$;

CREATE FUNCTION public.hc_candidature_privee_confirmer_piece_qa_v193(p_id uuid,p_hash text,p_code text,p_digest text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d private.hc_candidature_privee_qa_v193%ROWTYPE; p private.hc_candidature_privee_pieces_v193%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY');END IF;
 SELECT * INTO d FROM private.hc_candidature_privee_qa_v193 WHERE id=p_id AND secret_hash=p_hash AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR d.finalized_at IS NOT NULL THEN RETURN jsonb_build_object('ok',false,'code','INVALID_SCOPE');END IF;
 SELECT * INTO p FROM private.hc_candidature_privee_pieces_v193 WHERE dossier_id=d.id AND code=p_code AND sha256=p_digest;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE WHERE o.bucket_id='convoyeurs-documents' AND o.name=p.chemin AND o.metadata->>'mimetype'=p.mime AND o.metadata->>'size'=p.taille::text) THEN RETURN jsonb_build_object('ok',false,'code','STORAGE_UNCONFIRMED');END IF;
 UPDATE private.hc_candidature_privee_pieces_v193 SET confirmed_at=coalesce(confirmed_at,clock_timestamp()) WHERE dossier_id=d.id AND code=p_code;
 RETURN jsonb_build_object('ok',true,'chemin',p.chemin);
END $$;

CREATE FUNCTION public.hc_candidature_privee_finaliser_qa_v193(p_id uuid,p_hash text,p_video_hash text,p_profile jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d private.hc_candidature_privee_qa_v193%ROWTYPE; ids jsonb;
BEGIN
 IF auth.uid() IS NOT NULL OR p_profile IS NULL OR coalesce(p_video_hash,'')!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY');END IF;
 SELECT * INTO d FROM private.hc_candidature_privee_qa_v193 WHERE id=p_id AND secret_hash=p_hash AND expires_at>clock_timestamp() FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'code','INVALID_SCOPE');END IF;
 IF p_profile->>'email' IS DISTINCT FROM d.email OR p_profile->>'prenom' IS DISTINCT FROM 'Camille' OR p_profile->>'nom' IS DISTINCT FROM 'RECETTE V193' OR p_profile->>'telephone' IS DISTINCT FROM '0600000000' OR p_profile->>'civilite' IS DISTINCT FROM 'non_precise' OR p_profile->>'experience' IS NULL OR p_profile->'activites' IS DISTINCT FROM '["convoyage"]'::jsonb OR p_profile->'metiers' IS DISTINCT FROM '["convoyage"]'::jsonb THEN RETURN jsonb_build_object('ok',false,'code','QA_PROFILE_ONLY');END IF;
 IF d.finalized_at IS NOT NULL THEN
  IF EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=d.id AND c.email=d.email AND c.video_upload_jeton_hash=p_video_hash AND c.statut='video_attendue') THEN RETURN jsonb_build_object('ok',true,'id',d.id,'repeat',true);END IF;
  RETURN jsonb_build_object('ok',false,'code','CANDIDATURE_EXISTANTE');
 END IF;
 SELECT jsonb_object_agg(p.code,p.chemin) INTO ids FROM private.hc_candidature_privee_pieces_v193 p JOIN storage.objects o ON o.bucket_id='convoyeurs-documents' AND o.name=p.chemin JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE WHERE p.dossier_id=d.id AND p.confirmed_at IS NOT NULL AND o.metadata->>'mimetype'=p.mime AND o.metadata->>'size'=p.taille::text;
 IF ids IS NULL OR NOT(ids ?& ARRAY['identite','permis','kbis','rcpro']) THEN RETURN jsonb_build_object('ok',false,'code','MISSING_FILES');END IF;
 IF EXISTS(SELECT 1 FROM public.convoyeurs c WHERE lower(c.email)=d.email OR c.id=d.id) OR EXISTS(SELECT 1 FROM auth.users u WHERE lower(u.email)=d.email) THEN RETURN jsonb_build_object('ok',false,'code','EMAIL_DEJA_UTILISE');END IF;
 INSERT INTO public.convoyeurs(id,prenom,nom,civilite,email,telephone,experience,activites,metiers,id_url,permis_url,kbis_url,rc_pro_url,rib_iban,statut,video_upload_jeton_hash)
 VALUES(d.id,'Camille','RECETTE V193','non_precise',d.email,'0600000000',p_profile->>'experience',ARRAY['convoyage'],ARRAY['convoyage'],ids->>'identite',ids->>'permis',ids->>'kbis',ids->>'rcpro',NULL,'video_attendue',p_video_hash);
 UPDATE private.hc_candidature_privee_qa_v193 SET finalized_at=clock_timestamp() WHERE id=d.id;
 RETURN jsonb_build_object('ok',true,'id',d.id,'repeat',false);
END $$;
REVOKE ALL ON FUNCTION public.hc_candidature_privee_reserver_qa_v193(uuid,text,text),public.hc_candidature_privee_preparer_piece_qa_v193(uuid,text,text,text,text,integer),public.hc_candidature_privee_confirmer_piece_qa_v193(uuid,text,text,text),public.hc_candidature_privee_finaliser_qa_v193(uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_candidature_privee_reserver_qa_v193(uuid,text,text),public.hc_candidature_privee_preparer_piece_qa_v193(uuid,text,text,text,text,integer),public.hc_candidature_privee_confirmer_piece_qa_v193(uuid,text,text,text),public.hc_candidature_privee_finaliser_qa_v193(uuid,text,text,jsonb) TO service_role;

