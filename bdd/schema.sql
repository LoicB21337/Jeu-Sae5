-- =====================================================================
-- Base de données du jeu coopératif temporel - SAÉ S5
-- SGBD : PostgreSQL 16
-- Version 2 (décembre 2026), avec les comptes : pseudo + mot de passe
--
-- Nommage et principes de base du cours R4.03 (normalisation) :
--   - tables en anglais, au pluriel ; colonnes au singulier ;
--   - clé primaire en première colonne : entier auto-incrémenté (BIGINT),
--     nommée <table au singulier>_id ;
--   - clé étrangère : même nom et même type que la clé primaire visée,
--     précédé du rôle quand une table vise deux fois la même table ;
--   - colonnes d'audit dans chaque table, remplies par trigger ;
--   - aucune donnée calculée stockée : les calculs sont faits par des vues
--     (suffixe _v), les oui/non y sont des colonnes _flag (Y ou N).
--
-- Ce script est relancé à chaque déploiement (deploy.sh). Il crée ce qui
-- manque, remplace les vues et les fonctions, et n'efface aucune donnée.
-- Tout est fait dans une transaction : en cas d'erreur, rien n'est appliqué.
-- =====================================================================

\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

-- Une base créée avec une version précédente (tables en français) doit
-- d'abord passer par la migration.
DO $$
BEGIN
    IF to_regclass('partie') IS NOT NULL
       OR to_regclass('sessions') IS NOT NULL
       OR to_regclass('niveau_termine') IS NOT NULL
       OR to_regclass('joueur') IS NOT NULL
       OR to_regclass('reussite') IS NOT NULL
    THEN
        RAISE EXCEPTION 'Base créée avec une ancienne version du schéma : lancer d''abord migrations/001_passage_v2.sql';
    END IF;
END $$;


-- ---------------------------------------------------------------------
-- Tables
-- Les quatre dernières colonnes de chaque table sont les colonnes d'audit :
-- creation_date, created_by, last_modification_date, last_modified_by.
-- created_by et last_modified_by désignent le joueur qui a fait l'action ;
-- elles restent vides quand c'est le système (API, script d'installation).
-- ---------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS players (
    player_id               BIGINT GENERATED ALWAYS AS IDENTITY,
    nickname                VARCHAR(20) NOT NULL,
    password_hash           VARCHAR(100) NOT NULL,
    last_login_date         TIMESTAMPTZ NOT NULL DEFAULT now(),
    creation_date           TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by              BIGINT,
    last_modification_date  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_modified_by        BIGINT,
    CONSTRAINT pk_players PRIMARY KEY (player_id),
    CONSTRAINT fk_players_created_by FOREIGN KEY (created_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT fk_players_last_modified_by FOREIGN KEY (last_modified_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT ck_players_nickname CHECK (char_length(nickname) >= 3 AND nickname = btrim(nickname)),
    -- Seule une empreinte bcrypt est acceptée : un mot de passe en clair est refusé.
    CONSTRAINT ck_players_password_hash CHECK (password_hash ~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$'),
    CONSTRAINT ck_players_last_login CHECK (last_login_date >= creation_date),
    CONSTRAINT ck_players_audit_dates CHECK (last_modification_date >= creation_date)
);

-- Pseudo unique sans tenir compte des majuscules : Alice et alice sont le même pseudo.
CREATE UNIQUE INDEX IF NOT EXISTS uq_players_nickname ON players (lower(nickname));

-- Une base créée avant les comptes a un mot de passe facultatif : elle est
-- mise à niveau ici. Les nouveaux comptes sont toujours contrôlés. Si
-- d'anciens joueurs n'ont pas de mot de passe valide, le déploiement continue
-- avec un avertissement ; une fois ces joueurs supprimés, la relance de
-- schema.sql applique la règle à toute la table.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'players'::regclass
                     AND conname = 'ck_players_password_hash') THEN
        ALTER TABLE players ADD CONSTRAINT ck_players_password_hash
            CHECK (password_hash ~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$') NOT VALID;
    END IF;

    BEGIN
        ALTER TABLE players VALIDATE CONSTRAINT ck_players_password_hash;
        ALTER TABLE players ALTER COLUMN password_hash SET NOT NULL;
    EXCEPTION
        WHEN check_violation OR not_null_violation THEN
            RAISE WARNING 'Des joueurs n''ont pas de mot de passe valide et ne peuvent pas se connecter : les supprimer puis relancer schema.sql';
    END;
END $$;


-- Le joueur qui a le plus petit identifiant est toujours le premier :
-- la paire (alice, bob) ne peut donc être enregistrée que d'une seule façon.
CREATE TABLE IF NOT EXISTS duos (
    duo_id                  BIGINT GENERATED ALWAYS AS IDENTITY,
    first_player_id         BIGINT NOT NULL,
    second_player_id        BIGINT NOT NULL,
    creation_date           TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by              BIGINT,
    last_modification_date  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_modified_by        BIGINT,
    CONSTRAINT pk_duos PRIMARY KEY (duo_id),
    CONSTRAINT fk_duos_first_player FOREIGN KEY (first_player_id)
        REFERENCES players (player_id) ON DELETE CASCADE,
    CONSTRAINT fk_duos_second_player FOREIGN KEY (second_player_id)
        REFERENCES players (player_id) ON DELETE CASCADE,
    CONSTRAINT fk_duos_created_by FOREIGN KEY (created_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT fk_duos_last_modified_by FOREIGN KEY (last_modified_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT ck_duos_player_order CHECK (first_player_id < second_player_id),
    CONSTRAINT uq_duos_players UNIQUE (first_player_id, second_player_id),
    CONSTRAINT ck_duos_audit_dates CHECK (last_modification_date >= creation_date)
);

-- first_player_id est déjà couvert par l'index de uq_duos_players.
CREATE INDEX IF NOT EXISTS ix_duos_second_player ON duos (second_player_id);


CREATE TABLE IF NOT EXISTS worlds (
    world_id                BIGINT GENERATED ALWAYS AS IDENTITY,
    world_name              VARCHAR(50) NOT NULL,
    display_order           SMALLINT NOT NULL,
    creation_date           TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by              BIGINT,
    last_modification_date  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_modified_by        BIGINT,
    CONSTRAINT pk_worlds PRIMARY KEY (world_id),
    CONSTRAINT fk_worlds_created_by FOREIGN KEY (created_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT fk_worlds_last_modified_by FOREIGN KEY (last_modified_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT uq_worlds_name UNIQUE (world_name),
    CONSTRAINT uq_worlds_display_order UNIQUE (display_order),
    CONSTRAINT ck_worlds_display_order CHECK (display_order > 0),
    CONSTRAINT ck_worlds_audit_dates CHECK (last_modification_date >= creation_date)
);


CREATE TABLE IF NOT EXISTS levels (
    level_id                BIGINT GENERATED ALWAYS AS IDENTITY,
    world_id                BIGINT NOT NULL,
    level_number            SMALLINT NOT NULL,
    level_name              VARCHAR(100) NOT NULL,
    scene_code              VARCHAR(100) NOT NULL,
    creation_date           TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by              BIGINT,
    last_modification_date  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_modified_by        BIGINT,
    CONSTRAINT pk_levels PRIMARY KEY (level_id),
    CONSTRAINT fk_levels_world FOREIGN KEY (world_id)
        REFERENCES worlds (world_id) ON DELETE RESTRICT,
    CONSTRAINT fk_levels_created_by FOREIGN KEY (created_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT fk_levels_last_modified_by FOREIGN KEY (last_modified_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT uq_levels_world_number UNIQUE (world_id, level_number),
    CONSTRAINT uq_levels_scene_code UNIQUE (scene_code),
    CONSTRAINT ck_levels_number CHECK (level_number > 0),
    CONSTRAINT ck_levels_audit_dates CHECK (last_modification_date >= creation_date)
);


-- Une ligne = un niveau réussi par un duo, comme la table des temps au tour
-- du cours : une ligne par réussite plutôt qu'une colonne par niveau.
-- Toutes les réussites sont gardées ; le meilleur temps, la progression et
-- les classements en sont déduits. Un niveau interrompu (déconnexion,
-- abandon) n'est jamais enregistré.
-- past_player_id : joueur du duo qui jouait le passé ; l'autre joueur du
-- duo jouait le présent, ce n'est donc pas stocké.
-- creation_date est la date de la réussite.
CREATE TABLE IF NOT EXISTS completions (
    completion_id           BIGINT GENERATED ALWAYS AS IDENTITY,
    duo_id                  BIGINT NOT NULL,
    past_player_id          BIGINT NOT NULL,
    level_id                BIGINT NOT NULL,
    time_ms                 INTEGER NOT NULL,
    creation_date           TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by              BIGINT,
    last_modification_date  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_modified_by        BIGINT,
    CONSTRAINT pk_completions PRIMARY KEY (completion_id),
    CONSTRAINT fk_completions_duo FOREIGN KEY (duo_id)
        REFERENCES duos (duo_id) ON DELETE CASCADE,
    CONSTRAINT fk_completions_past_player FOREIGN KEY (past_player_id)
        REFERENCES players (player_id) ON DELETE CASCADE,
    CONSTRAINT fk_completions_level FOREIGN KEY (level_id)
        REFERENCES levels (level_id) ON DELETE RESTRICT,
    CONSTRAINT fk_completions_created_by FOREIGN KEY (created_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT fk_completions_last_modified_by FOREIGN KEY (last_modified_by)
        REFERENCES players (player_id) ON DELETE SET NULL,
    CONSTRAINT ck_completions_time CHECK (time_ms > 0),
    CONSTRAINT ck_completions_audit_dates CHECK (last_modification_date >= creation_date)
);

-- Réussites d'un duo sur un niveau, déjà triées par temps (déblocage, meilleur temps).
CREATE INDEX IF NOT EXISTS ix_completions_duo_level ON completions (duo_id, level_id, time_ms);
-- Réussites d'un niveau (classement, suppression d'un niveau).
CREATE INDEX IF NOT EXISTS ix_completions_level ON completions (level_id);
-- Réussites où un joueur jouait le passé (suppression d'un joueur).
CREATE INDEX IF NOT EXISTS ix_completions_past_player ON completions (past_player_id);


-- ---------------------------------------------------------------------
-- Colonnes d'audit, remplies par trigger dans toutes les tables
-- ---------------------------------------------------------------------

-- Joueur qui fait l'action : l'API le donne au début de la requête avec
--   SELECT set_config('app.player_id', '12', true);
-- Sans cette information, created_by / last_modified_by restent vides (système).
--
-- À l'insertion : creation_date vaut l'heure courante si elle n'est pas
-- donnée, et la dernière modification est initialisée avec la création.
-- À la modification : la création ne change jamais, la dernière
-- modification prend l'heure courante et le joueur de la requête.
-- Seule exception : quand un joueur est supprimé, ON DELETE SET NULL vide
-- created_by dans les lignes qu'il avait créées.
CREATE OR REPLACE FUNCTION set_audit_columns()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_player_id BIGINT := nullif(current_setting('app.player_id', true), '')::BIGINT;
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.creation_date := coalesce(NEW.creation_date, now());
        NEW.created_by := coalesce(NEW.created_by, v_player_id);
        NEW.last_modification_date := NEW.creation_date;
        NEW.last_modified_by := NEW.created_by;
    ELSE
        NEW.creation_date := OLD.creation_date;

        IF NEW.created_by IS NOT NULL
           OR EXISTS (SELECT 1 FROM players WHERE player_id = OLD.created_by) THEN
            NEW.created_by := OLD.created_by;
        END IF;

        NEW.last_modification_date := greatest(now(), OLD.creation_date);
        -- Vide si le joueur de la requête vient d'être supprimé (suppression de son compte).
        NEW.last_modified_by := (SELECT player_id FROM players WHERE player_id = v_player_id);
    END IF;

    RETURN NEW;
END $$;

CREATE OR REPLACE TRIGGER trg_players_audit
    BEFORE INSERT OR UPDATE ON players
    FOR EACH ROW EXECUTE FUNCTION set_audit_columns();

CREATE OR REPLACE TRIGGER trg_duos_audit
    BEFORE INSERT OR UPDATE ON duos
    FOR EACH ROW EXECUTE FUNCTION set_audit_columns();

CREATE OR REPLACE TRIGGER trg_worlds_audit
    BEFORE INSERT OR UPDATE ON worlds
    FOR EACH ROW EXECUTE FUNCTION set_audit_columns();

CREATE OR REPLACE TRIGGER trg_levels_audit
    BEFORE INSERT OR UPDATE ON levels
    FOR EACH ROW EXECUTE FUNCTION set_audit_columns();

CREATE OR REPLACE TRIGGER trg_completions_audit
    BEFORE INSERT OR UPDATE ON completions
    FOR EACH ROW EXECUTE FUNCTION set_audit_columns();


-- ---------------------------------------------------------------------
-- Vues : ce qui se déduit des tables est calculé, jamais stocké
-- ---------------------------------------------------------------------

-- Tous les niveaux dans l'ordre du jeu (monde par monde, puis par numéro),
-- avec pour chacun le niveau qui le précède. Le premier niveau du jeu
-- n'a pas de précédent.
CREATE OR REPLACE VIEW ordered_levels_v AS
SELECT l.level_id,
       l.world_id,
       w.world_name,
       w.display_order AS world_display_order,
       l.level_number,
       l.level_name,
       l.scene_code,
       LAG(l.level_id) OVER (ORDER BY w.display_order, l.level_number) AS previous_level_id
FROM levels l
JOIN worlds w ON w.world_id = l.world_id;


-- Meilleur temps de chaque duo sur chaque niveau qu'il a réussi.
CREATE OR REPLACE VIEW best_times_v AS
SELECT duo_id,
       level_id,
       min(time_ms)        AS best_time_ms,
       count(*)            AS completion_count,
       min(creation_date)  AS first_completion_date
FROM completions
GROUP BY duo_id, level_id;


-- Niveaux accessibles par chaque duo : le premier niveau du jeu, et chaque
-- niveau dont le duo a réussi le précédent.
CREATE OR REPLACE VIEW unlocked_levels_v AS
SELECT d.duo_id,
       o.level_id,
       o.world_id,
       o.world_name,
       o.world_display_order,
       o.level_number,
       o.level_name,
       o.scene_code,
       (CASE WHEN bt.level_id IS NULL THEN 'N' ELSE 'Y' END)::VARCHAR(1) AS completed_flag,
       bt.best_time_ms,
       coalesce(bt.completion_count, 0) AS completion_count
FROM duos d
CROSS JOIN ordered_levels_v o
LEFT JOIN best_times_v bt
       ON bt.duo_id = d.duo_id AND bt.level_id = o.level_id
WHERE o.previous_level_id IS NULL
   OR EXISTS (SELECT 1
              FROM completions c
              WHERE c.duo_id = d.duo_id
                AND c.level_id = o.previous_level_id);


-- Classement de chaque niveau : un duo y figure une fois, avec son meilleur
-- temps. Deux duos ex aequo ont le même rang.
CREATE OR REPLACE VIEW level_rankings_v AS
SELECT bt.level_id,
       l.scene_code,
       RANK() OVER (PARTITION BY bt.level_id ORDER BY bt.best_time_ms) AS ranking,
       bt.duo_id,
       p1.nickname AS first_player_nickname,
       p2.nickname AS second_player_nickname,
       bt.best_time_ms,
       bt.completion_count
FROM best_times_v bt
JOIN levels l   ON l.level_id = bt.level_id
JOIN duos d     ON d.duo_id = bt.duo_id
JOIN players p1 ON p1.player_id = d.first_player_id
JOIN players p2 ON p2.player_id = d.second_player_id;


-- Progression de chaque duo et classement général : d'abord le nombre de
-- niveaux réussis, puis le total des meilleurs temps (le plus petit gagne).
CREATE OR REPLACE VIEW duo_progress_v AS
SELECT RANK() OVER (ORDER BY count(bt.level_id) DESC,
                             sum(bt.best_time_ms) ASC NULLS LAST) AS ranking,
       d.duo_id,
       p1.nickname AS first_player_nickname,
       p2.nickname AS second_player_nickname,
       count(bt.level_id)            AS completed_level_count,
       (SELECT count(*) FROM levels) AS total_level_count,
       sum(bt.best_time_ms)          AS total_time_ms
FROM duos d
JOIN players p1 ON p1.player_id = d.first_player_id
JOIN players p2 ON p2.player_id = d.second_player_id
LEFT JOIN best_times_v bt ON bt.duo_id = d.duo_id
GROUP BY d.duo_id, p1.nickname, p2.nickname;


-- Historique des réussites, avec qui jouait le passé et qui jouait le présent.
CREATE OR REPLACE VIEW completion_history_v AS
SELECT c.completion_id,
       c.creation_date AS completion_date,
       c.duo_id,
       c.level_id,
       l.level_name,
       pp.nickname AS past_player_nickname,
       pr.nickname AS present_player_nickname,
       c.time_ms
FROM completions c
JOIN levels l   ON l.level_id = c.level_id
JOIN duos d     ON d.duo_id = c.duo_id
JOIN players pp ON pp.player_id = c.past_player_id
JOIN players pr ON pr.player_id = CASE WHEN c.past_player_id = d.first_player_id
                                       THEN d.second_player_id
                                       ELSE d.first_player_id END;


-- ---------------------------------------------------------------------
-- Règles vérifiées par trigger sur les réussites
-- ---------------------------------------------------------------------

-- On ne réussit qu'un niveau débloqué.
CREATE OR REPLACE FUNCTION check_level_unlocked()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_previous_level_id BIGINT;
BEGIN
    SELECT previous_level_id INTO v_previous_level_id
    FROM ordered_levels_v
    WHERE level_id = NEW.level_id;

    IF v_previous_level_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM completions
        WHERE duo_id = NEW.duo_id
          AND level_id = v_previous_level_id
    ) THEN
        RAISE EXCEPTION 'Le niveau % n''est pas débloqué pour le duo %', NEW.level_id, NEW.duo_id
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END $$;

CREATE OR REPLACE TRIGGER trg_completions_level_unlocked
    BEFORE INSERT OR UPDATE OF duo_id, level_id ON completions
    FOR EACH ROW
    EXECUTE FUNCTION check_level_unlocked();


-- Le joueur du passé fait partie du duo.
CREATE OR REPLACE FUNCTION check_past_player()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_first_player_id   BIGINT;
    v_second_player_id  BIGINT;
BEGIN
    SELECT first_player_id, second_player_id
    INTO v_first_player_id, v_second_player_id
    FROM duos
    WHERE duo_id = NEW.duo_id;

    -- Duo inconnu : la clé étrangère refusera la ligne.
    IF FOUND AND NEW.past_player_id NOT IN (v_first_player_id, v_second_player_id) THEN
        RAISE EXCEPTION 'Le joueur % ne fait pas partie du duo %', NEW.past_player_id, NEW.duo_id
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END $$;

CREATE OR REPLACE TRIGGER trg_completions_past_player
    BEFORE INSERT OR UPDATE OF duo_id, past_player_id ON completions
    FOR EACH ROW
    EXECUTE FUNCTION check_past_player();


-- ---------------------------------------------------------------------
-- Fonctions appelées par l'API
-- ---------------------------------------------------------------------

-- Comptes. Le mot de passe en clair n'arrive jamais dans la base : l'API
-- calcule son empreinte bcrypt à l'inscription, et compare le mot de passe
-- saisi à l'empreinte enregistrée à la connexion.
--
--   inscription : register_player(pseudo, empreinte)
--   connexion   : get_player_credentials(pseudo), vérification par l'API,
--                 puis connect_player(pseudo)

-- Crée un compte et renvoie l'identifiant du joueur. Les espaces au début
-- et à la fin du pseudo sont retirés. Refuse un pseudo déjà pris (même avec
-- d'autres majuscules), un compte sans mot de passe et un mot de passe qui
-- n'est pas une empreinte bcrypt. Ensuite, le nouveau joueur devient le
-- joueur de la requête pour les colonnes d'audit (jusqu'à la fin de la
-- transaction).
CREATE OR REPLACE FUNCTION register_player(p_nickname VARCHAR, p_password_hash VARCHAR)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_nickname   VARCHAR := btrim(p_nickname);
    v_player_id  BIGINT;
BEGIN
    -- Personne n'est encore connecté : le compte est créé par le système
    -- (created_by vide), même si un autre joueur a été désigné avant dans
    -- la même transaction.
    PERFORM set_config('app.player_id', '', true);

    INSERT INTO players (nickname, password_hash)
    VALUES (v_nickname, p_password_hash)
    RETURNING player_id INTO v_player_id;

    PERFORM set_config('app.player_id', v_player_id::TEXT, true);

    RETURN v_player_id;
EXCEPTION
    WHEN unique_violation THEN
        RAISE EXCEPTION 'Pseudo déjà pris : %', v_nickname
            USING ERRCODE = 'unique_violation';
END $$;


-- Identifiant et empreinte du mot de passe du joueur qui a ce pseudo, pour
-- que l'API vérifie le mot de passe saisi. Aucune ligne si le pseudo
-- n'existe pas.
CREATE OR REPLACE FUNCTION get_player_credentials(p_nickname VARCHAR)
RETURNS TABLE (player_id BIGINT, password_hash VARCHAR)
LANGUAGE sql
STABLE
AS $$
    SELECT p.player_id, p.password_hash
    FROM players p
    WHERE lower(p.nickname) = lower(btrim(p_nickname));
$$;


-- Connexion d'un joueur existant, une fois son mot de passe vérifié par
-- l'API : renvoie son identifiant et met à jour sa date de dernière
-- connexion. Ne crée jamais de compte. Le joueur connecté devient le joueur
-- de la requête pour les colonnes d'audit (jusqu'à la fin de la transaction).
CREATE OR REPLACE FUNCTION connect_player(p_nickname VARCHAR)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_player_id  BIGINT;
BEGIN
    SELECT player_id INTO v_player_id
    FROM players
    WHERE lower(nickname) = lower(btrim(p_nickname));

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Joueur inconnu : %', btrim(p_nickname)
            USING ERRCODE = 'no_data_found';
    END IF;

    PERFORM set_config('app.player_id', v_player_id::TEXT, true);

    UPDATE players
    SET last_login_date = now()
    WHERE player_id = v_player_id;

    RETURN v_player_id;
END $$;


-- Renvoie l'identifiant du duo formé par ces deux joueurs, donnés dans
-- n'importe quel ordre, et le crée s'il n'existe pas encore.
CREATE OR REPLACE FUNCTION get_duo(p_player_1 BIGINT, p_player_2 BIGINT)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_first   BIGINT := least(p_player_1, p_player_2);
    v_second  BIGINT := greatest(p_player_1, p_player_2);
    v_duo_id  BIGINT;
BEGIN
    SELECT duo_id INTO v_duo_id
    FROM duos
    WHERE first_player_id = v_first AND second_player_id = v_second;

    IF NOT FOUND THEN
        INSERT INTO duos (first_player_id, second_player_id)
        VALUES (v_first, v_second)
        ON CONFLICT (first_player_id, second_player_id) DO NOTHING
        RETURNING duo_id INTO v_duo_id;

        -- Duo créé au même moment par une autre connexion
        IF v_duo_id IS NULL THEN
            SELECT duo_id INTO v_duo_id
            FROM duos
            WHERE first_player_id = v_first AND second_player_id = v_second;
        END IF;
    END IF;

    RETURN v_duo_id;
END $$;


-- Enregistre la réussite d'un niveau par un duo.
-- p_past_player_id : le joueur du duo qui jouait le passé.
-- Renvoie le meilleur temps du duo sur ce niveau, cette réussite comprise.
CREATE OR REPLACE FUNCTION record_completion(
    p_duo_id          BIGINT,
    p_scene_code      VARCHAR,
    p_time_ms         INTEGER,
    p_past_player_id  BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_level_id      BIGINT;
    v_best_time_ms  INTEGER;
BEGIN
    SELECT level_id INTO v_level_id
    FROM levels
    WHERE scene_code = p_scene_code;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Niveau inconnu : %', p_scene_code
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM duos WHERE duo_id = p_duo_id) THEN
        RAISE EXCEPTION 'Duo inconnu : %', p_duo_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    -- Joueur du passé et déblocage du niveau : vérifiés par les triggers.
    INSERT INTO completions (duo_id, level_id, past_player_id, time_ms)
    VALUES (p_duo_id, v_level_id, p_past_player_id, p_time_ms);

    SELECT min(time_ms) INTO v_best_time_ms
    FROM completions
    WHERE duo_id = p_duo_id AND level_id = v_level_id;

    RETURN v_best_time_ms;
END $$;


-- ---------------------------------------------------------------------
-- Description des objets (reprise dans le dictionnaire des données)
-- ---------------------------------------------------------------------

COMMENT ON TABLE players IS 'Joueurs, reconnus par leur pseudo d''une partie à l''autre.';
COMMENT ON COLUMN players.player_id IS 'Identifiant du joueur, attribué par la base.';
COMMENT ON COLUMN players.nickname IS 'Pseudo du joueur, 3 à 20 caractères, sans espace au début ni à la fin. Unique sans tenir compte des majuscules.';
COMMENT ON COLUMN players.password_hash IS 'Empreinte (hash bcrypt) du mot de passe, calculée par l''API. Obligatoire. Le mot de passe en clair n''est jamais stocké.';
COMMENT ON COLUMN players.last_login_date IS 'Date de la dernière connexion, mise à jour par connect_player.';

COMMENT ON TABLE duos IS 'Paires de joueurs qui jouent ensemble. La progression appartient au duo.';
COMMENT ON COLUMN duos.duo_id IS 'Identifiant du duo, attribué par la base.';
COMMENT ON COLUMN duos.first_player_id IS 'Joueur du duo qui a le plus petit identifiant.';
COMMENT ON COLUMN duos.second_player_id IS 'Joueur du duo qui a le plus grand identifiant.';

COMMENT ON TABLE worlds IS 'Mondes : groupes de niveaux (environ 5 par monde), joués dans l''ordre.';
COMMENT ON COLUMN worlds.world_id IS 'Identifiant du monde, attribué par la base.';
COMMENT ON COLUMN worlds.world_name IS 'Nom affiché du monde.';
COMMENT ON COLUMN worlds.display_order IS 'Position du monde dans le jeu (1 = premier monde).';

COMMENT ON TABLE levels IS 'Niveaux du jeu. Le contenu est une scène Godot, la base n''en garde que la référence.';
COMMENT ON COLUMN levels.level_id IS 'Identifiant du niveau, attribué par la base.';
COMMENT ON COLUMN levels.world_id IS 'Monde auquel appartient le niveau.';
COMMENT ON COLUMN levels.level_number IS 'Position du niveau dans son monde (1 = premier niveau du monde).';
COMMENT ON COLUMN levels.level_name IS 'Nom affiché du niveau.';
COMMENT ON COLUMN levels.scene_code IS 'Nom de la scène Godot du niveau, utilisé par le jeu pour désigner le niveau.';

COMMENT ON TABLE completions IS 'Niveaux réussis par les duos. Toutes les réussites sont gardées.';
COMMENT ON COLUMN completions.completion_id IS 'Identifiant de la réussite, attribué par la base.';
COMMENT ON COLUMN completions.duo_id IS 'Duo qui a réussi le niveau.';
COMMENT ON COLUMN completions.past_player_id IS 'Joueur du duo qui jouait le passé ; l''autre joueur du duo jouait le présent.';
COMMENT ON COLUMN completions.level_id IS 'Niveau réussi.';
COMMENT ON COLUMN completions.time_ms IS 'Temps mis pour réussir le niveau, en millisecondes.';
COMMENT ON COLUMN completions.creation_date IS 'Date et heure de la réussite (colonne d''audit).';

-- Colonnes d'audit, identiques dans toutes les tables.
DO $$
DECLARE
    v_table TEXT;
BEGIN
    FOREACH v_table IN ARRAY ARRAY['players', 'duos', 'worlds', 'levels'] LOOP
        EXECUTE format('COMMENT ON COLUMN %I.creation_date IS %L', v_table,
                       'Date de création de la ligne (colonne d''audit).');
    END LOOP;

    FOREACH v_table IN ARRAY ARRAY['players', 'duos', 'worlds', 'levels', 'completions'] LOOP
        EXECUTE format('COMMENT ON COLUMN %I.created_by IS %L', v_table,
                       'Joueur qui a créé la ligne, vide si c''est le système (colonne d''audit).');
        EXECUTE format('COMMENT ON COLUMN %I.last_modification_date IS %L', v_table,
                       'Date de la dernière modification, égale à la création tant que la ligne n''a pas été modifiée (colonne d''audit).');
        EXECUTE format('COMMENT ON COLUMN %I.last_modified_by IS %L', v_table,
                       'Joueur qui a modifié la ligne en dernier, vide si c''est le système (colonne d''audit).');
    END LOOP;
END $$;

COMMENT ON COLUMN players.creation_date IS 'Date d''inscription du joueur (colonne d''audit).';
COMMENT ON COLUMN duos.creation_date IS 'Date de la première partie jouée ensemble (colonne d''audit).';

COMMENT ON VIEW ordered_levels_v IS 'Niveaux dans l''ordre du jeu, avec le niveau qui précède chacun.';
COMMENT ON VIEW best_times_v IS 'Meilleur temps, nombre de réussites et première réussite de chaque duo sur chaque niveau.';
COMMENT ON VIEW unlocked_levels_v IS 'Niveaux accessibles par chaque duo, réussis ou non.';
COMMENT ON VIEW level_rankings_v IS 'Classement des duos sur chaque niveau, par meilleur temps.';
COMMENT ON VIEW duo_progress_v IS 'Progression de chaque duo et classement général.';
COMMENT ON VIEW completion_history_v IS 'Réussites avec le joueur du passé et le joueur du présent.';

COMMENT ON FUNCTION register_player(VARCHAR, VARCHAR) IS 'Crée un compte (pseudo + empreinte bcrypt du mot de passe) et renvoie l''identifiant du joueur.';
COMMENT ON FUNCTION get_player_credentials(VARCHAR) IS 'Renvoie l''identifiant et l''empreinte du mot de passe d''un joueur, pour que l''API vérifie le mot de passe.';
COMMENT ON FUNCTION connect_player(VARCHAR) IS 'Connecte un joueur existant (mot de passe déjà vérifié par l''API) : renvoie son identifiant et met à jour sa dernière connexion.';
COMMENT ON FUNCTION get_duo(BIGINT, BIGINT) IS 'Renvoie l''identifiant du duo formé par deux joueurs, créé s''il n''existe pas.';
COMMENT ON FUNCTION record_completion(BIGINT, VARCHAR, INTEGER, BIGINT) IS 'Enregistre une réussite et renvoie le meilleur temps du duo sur ce niveau.';
COMMENT ON FUNCTION set_audit_columns() IS 'Remplit les colonnes d''audit à l''insertion et à la modification d''une ligne.';
COMMENT ON FUNCTION check_level_unlocked() IS 'Refuse une réussite sur un niveau que le duo n''a pas encore débloqué.';
COMMENT ON FUNCTION check_past_player() IS 'Refuse une réussite dont le joueur du passé ne fait pas partie du duo.';

COMMIT;
