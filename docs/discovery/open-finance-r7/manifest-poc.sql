-- R7 discovery only: run in empty disposable cluster.
CREATE SCHEMA complete_probe;
REVOKE ALL ON SCHEMA complete_probe FROM PUBLIC;
CREATE ROLE r7_ingester NOLOGIN;
CREATE ROLE r7_verifier NOLOGIN;
GRANT USAGE ON SCHEMA complete_probe TO r7_ingester,r7_verifier;
CREATE TABLE complete_probe.batch(id text PRIMARY KEY,sealed boolean NOT NULL DEFAULT false, verified_count integer, evidence_ref text);
CREATE TABLE complete_probe.row_data(batch_id text REFERENCES complete_probe.batch,external_id text,amount numeric NOT NULL,PRIMARY KEY(batch_id,external_id));
CREATE FUNCTION complete_probe.append(p_batch text,p_id text,p_amount numeric) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,complete_probe AS $$
DECLARE b complete_probe.batch%ROWTYPE;
BEGIN SELECT * INTO STRICT b FROM complete_probe.batch WHERE id=p_batch FOR UPDATE;
 IF b.sealed THEN RETURN 'SEALED'; END IF;
 INSERT INTO complete_probe.row_data VALUES(p_batch,p_id,p_amount);
 RETURN 'APPENDED';
END $$;
CREATE FUNCTION complete_probe.verify_and_seal(p_batch text,p_expected integer,p_terminal boolean,p_ref text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,complete_probe AS $$
DECLARE b complete_probe.batch%ROWTYPE;
BEGIN SELECT * INTO STRICT b FROM complete_probe.batch WHERE id=p_batch FOR UPDATE;
 IF b.sealed THEN
  IF b.verified_count=p_expected AND b.evidence_ref=p_ref AND p_terminal IS TRUE THEN RETURN 'REPLAY'; END IF;
  RETURN 'CONFLICT';
 END IF;
 IF p_terminal IS DISTINCT FROM true OR p_expected IS NULL OR p_expected<=0 OR p_ref IS NULL OR length(trim(p_ref))=0 OR p_expected<>(SELECT count(*) FROM complete_probe.row_data WHERE batch_id=p_batch) THEN RETURN 'INCOMPLETE'; END IF;
 UPDATE complete_probe.batch SET sealed=true,verified_count=p_expected,evidence_ref=p_ref WHERE id=p_batch;
 RETURN 'VERIFIED';
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA complete_probe FROM PUBLIC;
GRANT EXECUTE ON FUNCTION complete_probe.append(text,text,numeric) TO r7_ingester;
GRANT EXECUTE ON FUNCTION complete_probe.verify_and_seal(text,integer,boolean,text) TO r7_verifier;
INSERT INTO complete_probe.batch(id) VALUES ('synthetic');
SET ROLE r7_ingester;
DO $$ BEGIN
 IF complete_probe.append('synthetic','a',100)<>'APPENDED' THEN RAISE EXCEPTION 'append'; END IF;
 BEGIN PERFORM complete_probe.verify_and_seal('synthetic',1,true,'fixture'); RAISE EXCEPTION 'unauthorized seal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SET ROLE r7_verifier;
DO $$ BEGIN
 IF complete_probe.verify_and_seal('synthetic',2,true,'fixture')<>'INCOMPLETE' OR complete_probe.verify_and_seal('synthetic',1,false,'fixture')<>'INCOMPLETE' OR complete_probe.verify_and_seal('synthetic',1,true,NULL)<>'INCOMPLETE' THEN RAISE EXCEPTION 'incomplete accepted'; END IF;
 IF complete_probe.verify_and_seal('synthetic',1,true,'fixture')<>'VERIFIED' OR complete_probe.verify_and_seal('synthetic',1,true,'fixture')<>'REPLAY' OR complete_probe.verify_and_seal('synthetic',1,true,'other')<>'CONFLICT' THEN RAISE EXCEPTION 'verification'; END IF;
END $$;
RESET ROLE;
SET ROLE r7_ingester;
DO $$ BEGIN
 IF complete_probe.append('synthetic','b',200)<>'SEALED' THEN RAISE EXCEPTION 'post seal mutation'; END IF;
END $$;
RESET ROLE;
SELECT 'PASS independent manifest verification';
