-- R5 discovery only. Run in a fresh disposable database.
CREATE TABLE source_state(id text PRIMARY KEY, generation bigint NOT NULL DEFAULT 0, health text NOT NULL DEFAULT 'STALE');
CREATE TABLE batch(id text PRIMARY KEY, source_id text NOT NULL REFERENCES source_state, base_generation bigint NOT NULL, complete boolean NOT NULL DEFAULT false, authorized boolean NOT NULL DEFAULT false, state text NOT NULL DEFAULT 'STAGED', CHECK(state IN ('STAGED','COMMITTED')));
CREATE TABLE staged(batch_id text REFERENCES batch, asset text NOT NULL, currency text NOT NULL CHECK(currency IN ('BRL','USD')), amount numeric NOT NULL CHECK(amount NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)), PRIMARY KEY(batch_id,asset,currency));
CREATE TABLE snapshot(source_id text REFERENCES source_state, generation bigint NOT NULL, asset text NOT NULL, currency text NOT NULL, amount numeric NOT NULL, PRIMARY KEY(source_id,generation,asset,currency));
CREATE FUNCTION publish(p_batch text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE b batch%ROWTYPE; s source_state%ROWTYPE;
BEGIN
 SELECT * INTO STRICT b FROM batch WHERE id=p_batch FOR UPDATE;
 SELECT * INTO STRICT s FROM source_state WHERE id=b.source_id FOR UPDATE;
 IF b.state='COMMITTED' THEN RETURN 'REPLAY'; END IF;
 IF s.generation<>b.base_generation THEN RETURN 'STALE_GENERATION'; END IF;
 IF NOT b.complete OR NOT b.authorized OR NOT EXISTS(SELECT 1 FROM staged WHERE batch_id=b.id) THEN
  UPDATE source_state SET health='STALE' WHERE id=s.id;
  RETURN 'REJECTED';
 END IF;
 INSERT INTO snapshot SELECT s.id,s.generation+1,asset,currency,amount FROM staged WHERE batch_id=b.id;
 UPDATE source_state SET generation=s.generation+1,health='FRESH' WHERE id=s.id;
 UPDATE batch SET state='COMMITTED' WHERE id=b.id;
 RETURN 'COMMITTED';
END $$;
INSERT INTO source_state(id) VALUES ('synthetic');
INSERT INTO batch VALUES ('first','synthetic',0,true,true,'STAGED'),('old','synthetic',0,true,true,'STAGED'),('partial','synthetic',1,false,true,'STAGED'),('revoked','synthetic',1,true,false,'STAGED'),('empty','synthetic',1,true,true,'STAGED'),('second','synthetic',1,true,true,'STAGED'),('race-a','synthetic',2,true,true,'STAGED'),('race-b','synthetic',2,true,true,'STAGED');
INSERT INTO staged VALUES ('first','A','BRL',100),('first','A','USD',20),('old','A','BRL',900),('partial','A','BRL',700),('revoked','A','BRL',800),('second','A','BRL',0),('race-a','A','BRL',300),('race-b','A','BRL',400);
DO $$ BEGIN
 IF publish('first')<>'COMMITTED' OR publish('first')<>'REPLAY' THEN RAISE EXCEPTION 'first/replay'; END IF;
 IF (SELECT count(*) FROM snapshot WHERE generation=1)<>2 THEN RAISE EXCEPTION 'currency'; END IF;
 IF publish('old')<>'STALE_GENERATION' THEN RAISE EXCEPTION 'CAS'; END IF;
 IF publish('partial')<>'REJECTED' OR publish('revoked')<>'REJECTED' OR publish('empty')<>'REJECTED' THEN RAISE EXCEPTION 'feed'; END IF;
 IF (SELECT generation FROM source_state)<>1 OR (SELECT health FROM source_state)<>'STALE' THEN RAISE EXCEPTION 'preservation'; END IF;
 BEGIN INSERT INTO staged VALUES ('second','X','BRL','NaN'); RAISE EXCEPTION 'accepted NaN'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO staged VALUES ('second','X','BRL',NULL); RAISE EXCEPTION 'accepted missing'; EXCEPTION WHEN not_null_violation THEN NULL; END;
 BEGIN INSERT INTO staged VALUES ('second','A','BRL',9); RAISE EXCEPTION 'accepted duplicate'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
BEGIN; SELECT publish('second'); ROLLBACK;
DO $$ BEGIN
 IF (SELECT generation FROM source_state)<>1 OR EXISTS(SELECT 1 FROM snapshot WHERE generation=2) THEN RAISE EXCEPTION 'rollback'; END IF;
 IF publish('second')<>'COMMITTED' OR (SELECT amount FROM snapshot WHERE generation=2)<>0 OR (SELECT count(*) FROM snapshot WHERE generation=1)<>2 THEN RAISE EXCEPTION 'zero/history'; END IF;
END $$;
SELECT 'PASS finance sequential assertions';
