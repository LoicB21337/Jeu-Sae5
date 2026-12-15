-- =====================================================================
-- Tests de la base : vérifie la structure (S1 à S4), les règles de
-- nommage et les principes de base du cours R4.03 (N1 à N8) et les règles
-- de gestion RG1 à RG16 (voir docs/conception.md).
--
-- Les tests travaillent sur leurs propres données, dans une transaction
-- annulée à la fin : la base est exactement dans le même état après.
-- À lancer en local, après schema.sql :
--
--   psql -U jeu -d jeu -f tests/tests.sql
--
-- Chaque test affiche OK ou ECHEC. Le script se termine en erreur
-- si au moins un test échoue.
-- =====================================================================

\set ON_ERROR_STOP on
\pset footer off

-- Les résultats intermédiaires ne sont pas affichés, seulement le bilan final.
\o /dev/null
SET client_min_messages = warning;

BEGIN;

-- Les tests partent d'une base vide (l'effacement est annulé à la fin).
TRUNCATE completions, duos, levels, worlds, players CASCADE;

-- Aucun joueur de requête au départ (colonnes d'audit).
SELECT set_config('app.player_id', '', true);

CREATE TEMPORARY TABLE resultat (
    num     SERIAL,
    regle   TEXT,
    test    TEXT,
    ok      BOOLEAN,
    detail  TEXT
);

-- Enregistre le résultat d'une vérification.
CREATE FUNCTION pg_temp.verifier(p_regle TEXT, p_test TEXT, p_condition BOOLEAN)
RETURNS void
LANGUAGE sql
AS $$
    INSERT INTO resultat (regle, test, ok) VALUES (p_regle, p_test, coalesce(p_condition, false));
$$;

-- Exécute une requête qui doit être refusée avec le code d'erreur attendu.
-- Si la base l'accepte, la modification est annulée et le test échoue.
CREATE FUNCTION pg_temp.verifier_refus(p_regle TEXT, p_test TEXT, p_requete TEXT, p_code TEXT)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    BEGIN
        EXECUTE p_requete;
        RAISE EXCEPTION USING ERRCODE = 'ZZ001';
    EXCEPTION
        WHEN SQLSTATE 'ZZ001' THEN
            INSERT INTO resultat (regle, test, ok, detail)
            VALUES (p_regle, p_test, false, 'requête acceptée alors qu''elle devait être refusée');
        WHEN OTHERS THEN
            INSERT INTO resultat (regle, test, ok, detail)
            VALUES (p_regle, p_test, SQLSTATE = p_code,
                    CASE WHEN SQLSTATE = p_code THEN NULL
                         ELSE 'code ' || SQLSTATE || ' au lieu de ' || p_code || ' : ' || SQLERRM END);
    END;
END $$;

-- Tables du schéma
CREATE TEMPORARY VIEW t_tables AS
SELECT t.oid, t.relname::TEXT AS nom
FROM pg_class t
WHERE t.relnamespace = current_schema()::regnamespace
  AND t.relkind = 'r';

-- Clés étrangères du modèle, sans celles des colonnes d'audit
-- (created_by et last_modified_by, présentes dans toutes les tables).
CREATE TEMPORARY VIEW t_cles_etrangeres AS
SELECT c.*
FROM pg_constraint c
WHERE c.contype = 'f'
  AND c.connamespace = current_schema()::regnamespace
  AND NOT EXISTS (SELECT 1 FROM pg_attribute a
                  WHERE a.attrelid = c.conrelid
                    AND a.attnum = ANY (c.conkey)
                    AND a.attname IN ('created_by', 'last_modified_by'));


-- ---------------------------------------------------------------------
-- Structure du modèle
-- ---------------------------------------------------------------------

-- S1 : chaque table a une clé primaire
SELECT pg_temp.verifier('S1', 'chaque table a une clé primaire',
    NOT EXISTS (SELECT 1 FROM t_tables t
                WHERE NOT EXISTS (SELECT 1 FROM pg_constraint c
                                  WHERE c.conrelid = t.oid AND c.contype = 'p')));

-- S2 : aucune table n'est isolée (chaque table référence une autre table ou est référencée)
SELECT pg_temp.verifier('S2', 'aucune table isolée : toutes sont reliées par une clé étrangère (hors audit)',
    NOT EXISTS (SELECT 1 FROM t_tables t
                WHERE NOT EXISTS (SELECT 1 FROM t_cles_etrangeres c
                                  WHERE c.conrelid = t.oid OR c.confrelid = t.oid)));

-- S3 : chaque clé primaire est réutilisée par une clé étrangère d'une autre
--      table, sauf celle de completions, que rien ne référence
SELECT pg_temp.verifier('S3', 'chaque table, sauf completions, est référencée par une autre table',
    (SELECT array_agg(t.nom ORDER BY t.nom)
     FROM t_tables t
     WHERE NOT EXISTS (SELECT 1 FROM t_cles_etrangeres c WHERE c.confrelid = t.oid))
    = ARRAY['completions']);

-- S4 : chaque clé étrangère du modèle est couverte par un index
--      (jointures et suppressions rapides)
SELECT pg_temp.verifier('S4', 'chaque clé étrangère (hors audit) est couverte par un index',
    NOT EXISTS (SELECT 1 FROM t_cles_etrangeres c
                WHERE NOT EXISTS (SELECT 1 FROM pg_index i
                                  WHERE i.indrelid = c.conrelid
                                    AND (i.indkey::int2[])[0:cardinality(c.conkey) - 1] = c.conkey)));


-- ---------------------------------------------------------------------
-- Règles de nommage et principes de base du cours R4.03
-- ---------------------------------------------------------------------

-- N1 : une table porte le nom de ce qu'elle contient, au pluriel
SELECT pg_temp.verifier('N1', 'chaque nom de table est au pluriel',
    NOT EXISTS (SELECT 1 FROM t_tables WHERE nom NOT LIKE '%s'));

-- N2 : clé primaire sur une seule colonne, en première position,
--      nommée <table au singulier>_id
SELECT pg_temp.verifier('N2', 'clé primaire en 1re colonne, nommée <table au singulier>_id',
    NOT EXISTS (SELECT 1
                FROM t_tables t
                JOIN pg_constraint c ON c.conrelid = t.oid AND c.contype = 'p'
                JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = c.conkey[1]
                WHERE cardinality(c.conkey) <> 1
                   OR a.attnum <> 1
                   OR a.attname <> regexp_replace(t.nom, 's$', '') || '_id'));

-- N3 : clé primaire entière, auto-incrémentée, de même type partout (BIGINT)
SELECT pg_temp.verifier('N3', 'chaque clé primaire est un BIGINT auto-incrémenté (identity)',
    NOT EXISTS (SELECT 1
                FROM t_tables t
                JOIN pg_constraint c ON c.conrelid = t.oid AND c.contype = 'p'
                JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = c.conkey[1]
                WHERE a.atttypid <> 'bigint'::regtype OR a.attidentity = ''));

-- N4 : une clé étrangère a le même type que la clé primaire visée
SELECT pg_temp.verifier('N4', 'chaque clé étrangère a le même type que la clé visée',
    NOT EXISTS (SELECT 1
                FROM pg_constraint c
                JOIN pg_attribute a  ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
                JOIN pg_attribute ar ON ar.attrelid = c.confrelid AND ar.attnum = c.confkey[1]
                WHERE c.contype = 'f'
                  AND c.connamespace = current_schema()::regnamespace
                  AND a.atttypid <> ar.atttypid));

-- N5 : une clé étrangère porte le nom de la clé visée, éventuellement
--      précédé d'un rôle (first_player_id, past_player_id)
SELECT pg_temp.verifier('N5', 'chaque clé étrangère (hors audit) porte le nom de la clé visée',
    NOT EXISTS (SELECT 1
                FROM t_cles_etrangeres c
                JOIN pg_attribute a  ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
                JOIN pg_attribute ar ON ar.attrelid = c.confrelid AND ar.attnum = c.confkey[1]
                WHERE a.attname <> ar.attname
                  AND a.attname NOT LIKE '%\_' || ar.attname));

-- N6 : colonnes d'audit dans chaque table, remplies par le trigger d'audit
SELECT pg_temp.verifier('N6', 'chaque table a les 4 colonnes d''audit et le trigger qui les remplit',
    NOT EXISTS (SELECT 1
                FROM t_tables t
                WHERE (SELECT count(*)
                       FROM pg_attribute a
                       WHERE a.attrelid = t.oid
                         AND ((a.attname = 'creation_date'          AND a.atttypid = 'timestamptz'::regtype AND a.attnotnull)
                           OR (a.attname = 'created_by'             AND a.atttypid = 'bigint'::regtype)
                           OR (a.attname = 'last_modification_date' AND a.atttypid = 'timestamptz'::regtype AND a.attnotnull)
                           OR (a.attname = 'last_modified_by'       AND a.atttypid = 'bigint'::regtype))) <> 4
                   OR NOT EXISTS (SELECT 1 FROM pg_trigger g
                                  WHERE g.tgrelid = t.oid
                                    AND g.tgfoid = 'set_audit_columns'::regproc)));

-- N7 : vues suffixées de _v
SELECT pg_temp.verifier('N7', 'chaque vue est suffixée de _v',
    NOT EXISTS (SELECT 1 FROM pg_class v
                WHERE v.relnamespace = current_schema()::regnamespace
                  AND v.relkind = 'v'
                  AND v.relname NOT LIKE '%\_v'));

-- N8 : colonnes oui / non suffixées de _flag, de type VARCHAR(1)
SELECT pg_temp.verifier('N8', 'chaque colonne _flag est un VARCHAR(1) qui vaut Y ou N',
    EXISTS (SELECT 1 FROM information_schema.columns
            WHERE table_schema = current_schema() AND column_name LIKE '%\_flag')
    AND NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = current_schema()
                      AND column_name LIKE '%\_flag'
                      AND (data_type <> 'character varying' OR character_maximum_length <> 1)));


-- ---------------------------------------------------------------------
-- Données des tests : 2 mondes, 3 niveaux, 3 joueurs
-- ---------------------------------------------------------------------

-- Empreinte bcrypt d'un mot de passe, comme l'API en calcule.
\set mdp '$2a$10$MJqpkI5XsACRfMFhz9mBCu.Rz.HWg48yQpD.0MhSv/q1tIhjkf6Ne'

INSERT INTO worlds (world_name, display_order) VALUES ('Monde A', 1), ('Monde B', 2);

INSERT INTO levels (world_id, level_number, level_name, scene_code)
SELECT world_id, 1, 'A1', 'test_a1' FROM worlds WHERE display_order = 1;
INSERT INTO levels (world_id, level_number, level_name, scene_code)
SELECT world_id, 2, 'A2', 'test_a2' FROM worlds WHERE display_order = 1;
INSERT INTO levels (world_id, level_number, level_name, scene_code)
SELECT world_id, 1, 'B1', 'test_b1' FROM worlds WHERE display_order = 2;

SELECT register_player('alice', :'mdp') AS alice,
       register_player('bob',   :'mdp') AS bob,
       register_player('chloe', :'mdp') AS chloe
\gset

SELECT get_duo(:alice, :bob)   AS duo_ab,
       get_duo(:alice, :chloe) AS duo_ac
\gset

SELECT level_id AS a1 FROM levels WHERE scene_code = 'test_a1' \gset
SELECT level_id AS a2 FROM levels WHERE scene_code = 'test_a2' \gset
SELECT level_id AS b1 FROM levels WHERE scene_code = 'test_b1' \gset

-- register_player a désigné le dernier joueur inscrit comme joueur de la requête.
SELECT set_config('app.player_id', '', true);


-- ---------------------------------------------------------------------
-- RG1 : pseudo obligatoire, de 3 à 20 caractères, unique sans tenir
--       compte des majuscules
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG1', 'pseudo absent refusé',
    format('INSERT INTO players (nickname, password_hash) VALUES (NULL, %L)', :'mdp'), '23502');

SELECT pg_temp.verifier_refus('RG1', 'pseudo de 2 caractères refusé',
    format('INSERT INTO players (nickname, password_hash) VALUES (''ab'', %L)', :'mdp'), '23514');

SELECT pg_temp.verifier_refus('RG1', 'pseudo de 21 caractères refusé',
    format('INSERT INTO players (nickname, password_hash) VALUES (''abcdefghijklmnopqrstu'', %L)', :'mdp'), '22001');

SELECT pg_temp.verifier_refus('RG1', 'pseudo avec espaces autour refusé',
    format('INSERT INTO players (nickname, password_hash) VALUES ('' dave '', %L)', :'mdp'), '23514');

SELECT pg_temp.verifier_refus('RG1', 'pseudo déjà pris (ALICE) refusé',
    format('INSERT INTO players (nickname, password_hash) VALUES (''ALICE'', %L)', :'mdp'), '23505');

SELECT pg_temp.verifier('RG1', 'connect_player(''Alice'') retrouve alice',
    connect_player('Alice') = :alice);

SELECT register_player('  david  ', :'mdp') AS david \gset
SELECT pg_temp.verifier('RG1', 'register_player retire les espaces autour du pseudo',
    (SELECT nickname FROM players WHERE player_id = :david) = 'david');

SELECT set_config('app.player_id', '', true);


-- ---------------------------------------------------------------------
-- RG2 : un compte, c'est un pseudo et un mot de passe. Seule l'empreinte
--       bcrypt du mot de passe est stockée ; la connexion ne crée jamais
--       de compte
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG2', 'inscription avec un pseudo déjà pris (Alice) refusée',
    format('SELECT register_player(''Alice'', %L)', :'mdp'), '23505');

SELECT pg_temp.verifier_refus('RG2', 'compte sans mot de passe refusé',
    $q$SELECT register_player('gael', NULL)$q$, '23502');

SELECT pg_temp.verifier_refus('RG2', 'mot de passe en clair refusé',
    $q$SELECT register_player('gael', 'motdepasse')$q$, '23514');

SELECT pg_temp.verifier_refus('RG2', 'connexion avec un pseudo inconnu refusée',
    $q$SELECT connect_player('inconnu')$q$, 'P0002');

SELECT pg_temp.verifier('RG2', 'la connexion refusée n''a pas créé de compte',
    NOT EXISTS (SELECT 1 FROM players WHERE nickname = 'inconnu'));

SELECT pg_temp.verifier('RG2', 'get_player_credentials(''ALICE'') renvoie alice et son empreinte',
    (SELECT player_id = :alice AND password_hash = :'mdp' FROM get_player_credentials('ALICE')));

SELECT pg_temp.verifier('RG2', 'get_player_credentials ne renvoie rien pour un pseudo inconnu',
    NOT EXISTS (SELECT 1 FROM get_player_credentials('inconnu')));

SELECT set_config('app.player_id', '', true);


-- ---------------------------------------------------------------------
-- RG3 : un duo est formé de deux joueurs différents qui existent
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG3', 'duo d''un joueur avec lui-même refusé',
    format('INSERT INTO duos (first_player_id, second_player_id) VALUES (%s, %s)', :alice, :alice), '23514');

SELECT pg_temp.verifier_refus('RG3', 'duo avec un joueur inexistant refusé',
    format('INSERT INTO duos (first_player_id, second_player_id) VALUES (%s, 999999)', :alice), '23503');


-- ---------------------------------------------------------------------
-- RG4 : deux joueurs forment au plus un duo, quel que soit l'ordre
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG4', 'même duo en double refusé',
    format('INSERT INTO duos (first_player_id, second_player_id) VALUES (%s, %s)', :alice, :bob), '23505');

SELECT pg_temp.verifier_refus('RG4', 'duo enregistré à l''envers refusé',
    format('INSERT INTO duos (first_player_id, second_player_id) VALUES (%s, %s)', :bob, :alice), '23514');

SELECT pg_temp.verifier('RG4', 'get_duo(bob, alice) = get_duo(alice, bob)',
    get_duo(:bob, :alice) = :duo_ab);


-- ---------------------------------------------------------------------
-- RG5 : un niveau appartient à un seul monde et a un numéro unique dans
--       ce monde ; sa scène Godot est unique ; un monde a une position unique
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG5', 'niveau sans monde refusé',
    $q$INSERT INTO levels (world_id, level_number, level_name, scene_code) VALUES (NULL, 9, 'X', 'test_x')$q$, '23502');

SELECT pg_temp.verifier_refus('RG5', 'niveau dans un monde inexistant refusé',
    $q$INSERT INTO levels (world_id, level_number, level_name, scene_code) VALUES (999999, 9, 'X', 'test_x')$q$, '23503');

SELECT pg_temp.verifier_refus('RG5', 'numéro déjà utilisé dans le monde refusé',
    $q$INSERT INTO levels (world_id, level_number, level_name, scene_code)
       SELECT world_id, 1, 'X', 'test_x' FROM worlds WHERE display_order = 1$q$, '23505');

SELECT pg_temp.verifier_refus('RG5', 'scène Godot déjà utilisée refusée',
    $q$INSERT INTO levels (world_id, level_number, level_name, scene_code)
       SELECT world_id, 9, 'X', 'test_a1' FROM worlds WHERE display_order = 1$q$, '23505');

SELECT pg_temp.verifier_refus('RG5', 'deux mondes à la même position refusés',
    $q$INSERT INTO worlds (world_name, display_order) VALUES ('Monde C', 1)$q$, '23505');


-- ---------------------------------------------------------------------
-- RG6 : sont débloqués le premier niveau du jeu et chaque niveau dont le
--       duo a réussi le précédent, y compris d'un monde au suivant
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier('RG6', 'nouveau duo : seul le premier niveau est débloqué',
    (SELECT array_agg(level_id) FROM unlocked_levels_v WHERE duo_id = :duo_ab) = ARRAY[:a1]::BIGINT[]);

SELECT record_completion(:duo_ab, 'test_a1', 60000, :alice);

SELECT pg_temp.verifier('RG6', 'après A1 : A2 est débloqué',
    (SELECT array_agg(level_id ORDER BY level_id) FROM unlocked_levels_v WHERE duo_id = :duo_ab)
    = ARRAY[:a1, :a2]::BIGINT[]);

SELECT record_completion(:duo_ab, 'test_a2', 70000, :bob);

SELECT pg_temp.verifier('RG6', 'après le dernier niveau du monde A : B1 est débloqué',
    EXISTS (SELECT 1 FROM unlocked_levels_v WHERE duo_id = :duo_ab AND level_id = :b1));

SELECT pg_temp.verifier('RG6', 'la progression d''un duo ne débloque rien pour un autre',
    (SELECT count(*) FROM unlocked_levels_v WHERE duo_id = :duo_ac) = 1);

SELECT pg_temp.verifier('RG6', 'completed_flag : Y pour A1 réussi, N pour B1 pas encore réussi',
    (SELECT string_agg(completed_flag, '' ORDER BY level_id) FROM unlocked_levels_v
     WHERE duo_id = :duo_ab AND level_id IN (:a1, :b1)) = 'YN');


-- ---------------------------------------------------------------------
-- RG7 : un duo ne peut réussir qu'un niveau débloqué
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG7', 'réussir A2 sans avoir réussi A1 refusé',
    format($q$INSERT INTO completions (duo_id, level_id, past_player_id, time_ms)
              VALUES (%s, %s, %s, 50000)$q$, :duo_ac, :a2, :alice), '23514');

SELECT pg_temp.verifier_refus('RG7', 'même refus en passant par record_completion',
    format($q$SELECT record_completion(%s, 'test_b1', 50000, %s)$q$, :duo_ac, :alice), '23514');


-- ---------------------------------------------------------------------
-- RG8 : chaque réussite est gardée ; le meilleur temps est le plus petit
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier('RG8', 'un temps moins bon est gardé mais ne change pas le meilleur',
    record_completion(:duo_ab, 'test_a1', 90000, :bob) = 60000);

SELECT pg_temp.verifier('RG8', 'un meilleur temps devient le meilleur',
    record_completion(:duo_ab, 'test_a1', 55000, :alice) = 55000);

SELECT pg_temp.verifier('RG8', 'les trois réussites de A1 sont toutes gardées',
    (SELECT completion_count FROM best_times_v WHERE duo_id = :duo_ab AND level_id = :a1) = 3);


-- ---------------------------------------------------------------------
-- RG9 : un temps est un nombre de millisecondes strictement positif
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG9', 'temps nul refusé',
    format($q$SELECT record_completion(%s, 'test_a1', 0, %s)$q$, :duo_ac, :alice), '23514');

SELECT pg_temp.verifier_refus('RG9', 'temps négatif refusé',
    format($q$SELECT record_completion(%s, 'test_a1', -10, %s)$q$, :duo_ac, :alice), '23514');


-- ---------------------------------------------------------------------
-- RG10 : une réussite dit qui jouait le passé et qui jouait le présent ;
--        le joueur du passé fait partie du duo
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier('RG10', 'l''historique retrouve le joueur du passé et celui du présent',
    (SELECT past_player_nickname || '/' || present_player_nickname FROM completion_history_v
     WHERE duo_id = :duo_ab AND level_id = :a2) = 'bob/alice');

SELECT pg_temp.verifier_refus('RG10', 'joueur du passé extérieur au duo refusé',
    format($q$SELECT record_completion(%s, 'test_a1', 50000, %s)$q$, :duo_ac, :bob), '23514');

SELECT pg_temp.verifier_refus('RG10', 'joueur du passé absent refusé',
    format($q$SELECT record_completion(%s, 'test_a1', 50000, NULL)$q$, :duo_ac), '23502');

SELECT pg_temp.verifier_refus('RG10', 'réussite déplacée vers un duo dont le joueur du passé ne fait pas partie refusée',
    format($q$UPDATE completions SET duo_id = %s
              WHERE duo_id = %s AND past_player_id = %s$q$, :duo_ac, :duo_ab, :bob), '23514');


-- ---------------------------------------------------------------------
-- RG11 : on n'enregistre une réussite que pour un niveau et un duo qui existent
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG11', 'scène Godot inconnue refusée',
    format($q$SELECT record_completion(%s, 'scene_inexistante', 50000, %s)$q$, :duo_ab, :alice), 'P0002');

SELECT pg_temp.verifier_refus('RG11', 'duo inconnu refusé',
    format($q$SELECT record_completion(999999, 'test_a1', 50000, %s)$q$, :alice), '23503');


-- ---------------------------------------------------------------------
-- RG12 : supprimer un joueur supprime ses duos et leurs réussites ;
--        un niveau réussi ou un monde qui a des niveaux ne peut pas être supprimé
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier_refus('RG12', 'suppression d''un niveau déjà réussi refusée',
    format('DELETE FROM levels WHERE level_id = %s', :a1), '23503');

SELECT pg_temp.verifier_refus('RG12', 'suppression d''un monde qui a des niveaux refusée',
    $q$DELETE FROM worlds WHERE display_order = 1$q$, '23503');

SELECT record_completion(:duo_ac, 'test_a1', 65000, :chloe);

-- chloe crée aussi un monde, pour vérifier les colonnes d'audit (RG16)
SELECT set_config('app.player_id', :'chloe', true);
INSERT INTO worlds (world_name, display_order) VALUES ('Monde C', 3);
SELECT set_config('app.player_id', '', true);

DELETE FROM players WHERE player_id = :chloe;

SELECT pg_temp.verifier('RG12', 'suppression de chloe : son duo est supprimé',
    NOT EXISTS (SELECT 1 FROM duos WHERE duo_id = :duo_ac));

SELECT pg_temp.verifier('RG12', 'suppression de chloe : les réussites de son duo sont supprimées',
    NOT EXISTS (SELECT 1 FROM completions WHERE duo_id = :duo_ac));


-- ---------------------------------------------------------------------
-- RG13 : classement d'un niveau par meilleur temps, un duo une seule fois,
--        ex aequo au même rang
-- ---------------------------------------------------------------------

SELECT register_player('emma', :'mdp') AS emma \gset
SELECT set_config('app.player_id', '', true);
SELECT get_duo(:bob, :emma) AS duo_be \gset
SELECT get_duo(:alice, :emma) AS duo_ae \gset
SELECT record_completion(:duo_be, 'test_a1', 40000, :emma);
SELECT record_completion(:duo_ae, 'test_a1', 55000, :alice);

SELECT pg_temp.verifier('RG13', 'le meilleur temps est premier',
    (SELECT duo_id FROM level_rankings_v WHERE level_id = :a1 AND ranking = 1) = :duo_be);

SELECT pg_temp.verifier('RG13', 'un duo n''apparaît qu''une fois, même avec plusieurs réussites',
    (SELECT count(*) FROM level_rankings_v WHERE level_id = :a1 AND duo_id = :duo_ab) = 1);

SELECT pg_temp.verifier('RG13', 'deux duos ex aequo ont le même rang',
    (SELECT count(*) FROM level_rankings_v WHERE level_id = :a1 AND ranking = 2) = 2);


-- ---------------------------------------------------------------------
-- RG14 : progression de chaque duo et classement général (niveaux réussis,
--        puis total des meilleurs temps)
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier('RG14', 'alice + bob : 2 niveaux réussis sur 3',
    (SELECT completed_level_count || '/' || total_level_count FROM duo_progress_v WHERE duo_id = :duo_ab) = '2/3');

SELECT pg_temp.verifier('RG14', 'le total compte le meilleur temps de chaque niveau',
    (SELECT total_time_ms FROM duo_progress_v WHERE duo_id = :duo_ab) = 55000 + 70000);

SELECT pg_temp.verifier('RG14', 'le duo qui a réussi le plus de niveaux est premier',
    (SELECT duo_id FROM duo_progress_v WHERE ranking = 1) = :duo_ab);


-- ---------------------------------------------------------------------
-- RG15 : la date de dernière connexion est mise à jour à chaque connexion
--        et n'est jamais antérieure à l'inscription
-- ---------------------------------------------------------------------

-- franck s'est inscrit il y a 10 jours et s'est connecté il y a 2 jours.
INSERT INTO players (nickname, password_hash, creation_date, last_login_date)
VALUES ('franck', :'mdp', now() - interval '10 days', now() - interval '2 days')
RETURNING player_id AS franck \gset

SELECT connect_player('franck');

SELECT pg_temp.verifier('RG15', 'connect_player met à jour la dernière connexion',
    (SELECT last_login_date FROM players WHERE player_id = :franck) = now());

SELECT pg_temp.verifier_refus('RG15', 'dernière connexion avant l''inscription refusée',
    format($q$UPDATE players SET last_login_date = creation_date - interval '1 day'
              WHERE player_id = %s$q$, :franck), '23514');


-- ---------------------------------------------------------------------
-- RG16 : traçabilité. Chaque ligne garde sa date de création, le joueur qui
--        l'a créée, la date de sa dernière modification et le joueur qui l'a
--        faite (vide quand c'est le système) ; la création ne change jamais
-- ---------------------------------------------------------------------

SELECT pg_temp.verifier('RG16', 'connexion de franck : dernière modification datée et faite par franck',
    (SELECT last_modification_date = now() AND last_modified_by = :franck
            AND creation_date = now() - interval '10 days'
     FROM players WHERE player_id = :franck));

SELECT set_config('app.player_id', '', true);

SELECT pg_temp.verifier('RG16', 'ligne créée par le système : created_by vide, modification = création',
    (SELECT created_by IS NULL AND last_modified_by IS NULL
            AND last_modification_date = creation_date
     FROM worlds WHERE display_order = 1));

SELECT set_config('app.player_id', :'emma', true);
UPDATE worlds SET world_name = 'Monde A bis',
                  creation_date = now() - interval '1 year',
                  created_by = :emma
WHERE display_order = 1;
SELECT set_config('app.player_id', '', true);

SELECT pg_temp.verifier('RG16', 'modification : la date et l''auteur de la création ne changent pas',
    (SELECT creation_date = now() AND created_by IS NULL
     FROM worlds WHERE display_order = 1));

SELECT pg_temp.verifier('RG16', 'modification : last_modified_by = joueur de la requête',
    (SELECT last_modified_by FROM worlds WHERE display_order = 1) = :emma);

SELECT pg_temp.verifier('RG16', 'joueur supprimé : ses lignes restent, created_by devient vide',
    (SELECT created_by IS NULL FROM worlds WHERE world_name = 'Monde C'));

-- emma supprime son propre compte (elle est le joueur de la requête).
SELECT set_config('app.player_id', :'emma', true);
DELETE FROM players WHERE player_id = :emma;
SELECT set_config('app.player_id', '', true);

SELECT pg_temp.verifier('RG16', 'un joueur qui supprime son compte : last_modified_by devient vide',
    (SELECT last_modified_by IS NULL FROM worlds WHERE display_order = 1));


-- ---------------------------------------------------------------------
-- Résultats
-- ---------------------------------------------------------------------

\o

SELECT num AS "n°",
       regle AS "règle",
       test,
       CASE WHEN ok THEN 'OK' ELSE 'ECHEC' END AS "résultat",
       coalesce(detail, '') AS "détail"
FROM resultat
ORDER BY num;

SELECT count(*) FILTER (WHERE ok)     AS "tests réussis",
       count(*) FILTER (WHERE NOT ok) AS "tests échoués"
FROM resultat;

\o /dev/null

DO $$
DECLARE
    v_echecs INTEGER;
BEGIN
    SELECT count(*) INTO v_echecs FROM resultat WHERE NOT ok;
    IF v_echecs > 0 THEN
        RAISE EXCEPTION '% test(s) en échec', v_echecs;
    END IF;
END $$;

ROLLBACK;
