-- R6 discovery: fresh isolated database only.
CREATE SCHEMA probe;
REVOKE ALL ON SCHEMA probe FROM PUBLIC;
CREATE ROLE r6_ingest NOLOGIN;
CREATE ROLE r6_consent NOLOGIN;
CREATE ROLE r6_reader NOLOGIN;
GRANT USAGE ON SCHEMA probe TO r6_ingest,r6_consent,r6_reader;
CREATE TABLE probe.source(id text PRIMARY KEY, epoch bigint NOT NULL DEFAULT 0, allowed boolean NOT NULL DEFAULT true, generation bigint NOT NULL DEFAULT 0, health text NOT NULL DEFAULT 'STALE');
CREATE TABLE probe.batch(id text PRIMARY KEY, source_id text NOT NULL REFERENCES probe.source, epoch bigint NOT NULL, base_generation bigint NOT NULL, sealed boolean NOT NULL DEFAULT false, committed boolean NOT NULL DEFAULT false);
CREATE TABLE probe.stage(batch_id text REFERENCES probe.batch, asset text NOT NULL, amount numeric NOT NULL CHECK(amount NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)), PRIMARY KEY(batch_id,asset));
CREATE TABLE probe.snapshot(source_id text REFERENCES probe.source, generation bigint NOT NULL, asset text NOT NULL, amount numeric NOT NULL, PRIMARY KEY(source_id,generation,asset));
CREATE FUNCTION probe.start_batch(p_id text,p_source text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,probe AS $$
DECLARE s probe.source%ROWTYPE;
BEGIN SELECT * INTO STRICT s FROM probe.source WHERE id=p_source FOR UPDATE;
 IF NOT s.allowed THEN RETURN 'REVOKED'; END IF;
 INSERT INTO probe.batch(id,source_id,epoch,base_generation) VALUES(p_id,s.id,s.epoch,s.generation);
 RETURN 'STARTED'; END $$;
CREATE FUNCTION probe.append(p_id text,p_asset text,p_amount numeric) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,probe AS $$
DECLARE b probe.batch%ROWTYPE; s probe.source%ROWTYPE;
BEGIN SELECT * INTO STRICT s FROM probe.source WHERE id=(SELECT source_id FROM probe.batch WHERE id=p_id) FOR UPDATE;
 SELECT * INTO STRICT b FROM probe.batch WHERE id=p_id FOR UPDATE;
 IF b.sealed THEN RETURN 'SEALED'; END IF;
 IF NOT s.allowed OR s.epoch<>b.epoch THEN RETURN 'REVOKED'; END IF;
 INSERT INTO probe.stage VALUES(p_id,p_asset,p_amount);
 RETURN 'APPENDED'; END $$;
CREATE FUNCTION probe.seal(p_id text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,probe AS $$
DECLARE b probe.batch%ROWTYPE; s probe.source%ROWTYPE;
BEGIN SELECT * INTO STRICT s FROM probe.source WHERE id=(SELECT source_id FROM probe.batch WHERE id=p_id) FOR UPDATE;
 SELECT * INTO STRICT b FROM probe.batch WHERE id=p_id FOR UPDATE;
 IF NOT s.allowed OR s.epoch<>b.epoch THEN RETURN 'REVOKED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM probe.stage WHERE batch_id=p_id) THEN RETURN 'EMPTY'; END IF;
 UPDATE probe.batch SET sealed=true WHERE id=p_id;
 RETURN 'SEALED'; END $$;
CREATE FUNCTION probe.publish(p_id text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,probe AS $$
DECLARE b probe.batch%ROWTYPE; s probe.source%ROWTYPE;
BEGIN SELECT * INTO STRICT s FROM probe.source WHERE id=(SELECT source_id FROM probe.batch WHERE id=p_id) FOR UPDATE;
 SELECT * INTO STRICT b FROM probe.batch WHERE id=p_id FOR UPDATE;
 IF NOT s.allowed OR s.epoch<>b.epoch THEN RETURN 'REVOKED'; END IF;
 IF b.committed THEN RETURN 'REPLAY'; END IF;
 IF NOT b.sealed THEN RETURN 'UNSEALED'; END IF;
 IF s.generation<>b.base_generation THEN RETURN 'STALE_GENERATION'; END IF;
 INSERT INTO probe.snapshot SELECT s.id,s.generation+1,asset,amount FROM probe.stage WHERE batch_id=p_id;
 UPDATE probe.source SET generation=generation+1,health='FRESH' WHERE id=s.id;
 UPDATE probe.batch SET committed=true WHERE id=p_id;
 RETURN 'COMMITTED'; END $$;
CREATE FUNCTION probe.revoke(p_source text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,probe AS $$
BEGIN UPDATE probe.source SET allowed=false,epoch=epoch+1,health='REVOKED' WHERE id=p_source AND allowed;
 RETURN 'REVOKED'; END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA probe FROM PUBLIC;
GRANT EXECUTE ON FUNCTION probe.start_batch(text,text),probe.append(text,text,numeric),probe.seal(text),probe.publish(text) TO r6_ingest;
GRANT EXECUTE ON FUNCTION probe.revoke(text) TO r6_consent;
GRANT SELECT ON probe.source,probe.snapshot TO r6_reader;
INSERT INTO probe.source(id) VALUES ('s'),('race');
SET ROLE r6_ingest;
DO $$ BEGIN
 IF probe.start_batch('first','s')<>'STARTED' OR probe.publish('first')<>'UNSEALED' OR probe.seal('first')<>'EMPTY' THEN RAISE EXCEPTION 'initial'; END IF;
 IF probe.append('first','a',100)<>'APPENDED' OR probe.seal('first')<>'SEALED' OR probe.append('first','b',999)<>'SEALED' OR probe.publish('first')<>'COMMITTED' OR probe.publish('first')<>'REPLAY' THEN RAISE EXCEPTION 'seal/replay'; END IF;
 BEGIN UPDATE probe.stage SET amount=999; RAISE EXCEPTION 'direct write allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM probe.snapshot; RAISE EXCEPTION 'delete allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM probe.revoke('s'); RAISE EXCEPTION 'revoke allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF probe.start_batch('pending','s')<>'STARTED' OR probe.append('pending','a',200)<>'APPENDED' OR probe.seal('pending')<>'SEALED' THEN RAISE EXCEPTION 'pending'; END IF;
 IF probe.start_batch('race-b','race')<>'STARTED' OR probe.append('race-b','a',200)<>'APPENDED' OR probe.seal('race-b')<>'SEALED' THEN RAISE EXCEPTION 'race setup'; END IF;
END $$;
RESET ROLE;
SET ROLE r6_consent;
SELECT probe.revoke('s');
RESET ROLE;
SET ROLE r6_ingest;
DO $$ BEGIN IF probe.publish('pending')<>'REVOKED' OR probe.start_batch('new','s')<>'REVOKED' THEN RAISE EXCEPTION 'revocation'; END IF; END $$;
RESET ROLE;
SET ROLE r6_reader;
DO $$ BEGIN
 IF (SELECT generation FROM probe.source WHERE id='s')<>1 OR (SELECT health FROM probe.source WHERE id='s')<>'REVOKED' OR (SELECT amount FROM probe.snapshot WHERE source_id='s')<>100 THEN RAISE EXCEPTION 'preservation'; END IF;
 BEGIN PERFORM probe.publish('pending'); RAISE EXCEPTION 'reader publish allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SELECT 'PASS sealed staging, role boundaries, revocation and history';
