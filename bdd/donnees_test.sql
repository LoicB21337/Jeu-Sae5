-- =====================================================================
-- Jeu de données de test (développement local uniquement, jamais sur la VM)
-- À charger après schema.sql. Les noms des mondes et des niveaux sont
-- provisoires, en attendant la liste définitive de l'équipe.
-- Les dates sont données à l'insertion (creation_date) pour avoir un
-- historique réaliste ; en temps normal, le trigger d'audit met l'heure
-- courante.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

INSERT INTO worlds (world_name, display_order) VALUES
    ('La forêt',     1),
    ('Les ruines',   2);

INSERT INTO levels (world_id, level_number, level_name, scene_code)
SELECT w.world_id, v.level_number, v.level_name, v.scene_code
FROM (VALUES
    (1, 1, 'Premiers pas', 'monde1_niveau1'),
    (1, 2, 'Le bouton',    'monde1_niveau2'),
    (1, 3, 'La grille',    'monde1_niveau3'),
    (2, 1, 'Le cube',      'monde2_niveau1'),
    (2, 2, 'Le pont',      'monde2_niveau2')
) AS v (world_display_order, level_number, level_name, scene_code)
JOIN worlds w ON w.display_order = v.world_display_order
ORDER BY v.world_display_order, v.level_number;

-- Le mot de passe de tous les joueurs de test est « motdepasse » ; la base
-- n'en garde que l'empreinte bcrypt, comme l'API le fera.
INSERT INTO players (nickname, password_hash, creation_date, last_login_date) VALUES
    ('alice', '$2a$10$ZCU5sz0SEorAZ53cDMufa.RQzRo6REEEbodn1w7LilSRCO4nknvVG', now() - interval '20 days', now() - interval '1 day'),
    ('bob',   '$2a$10$Uz8ItRzsI5tQIayucLClH.qawln.fEgyP25wY8qNd8.99Sff5J4ou', now() - interval '20 days', now() - interval '1 day'),
    ('chloe', '$2a$10$74DEUbX7fOWM.V.cMrErcOK7S4Bl3yz85teFrVc9OVwRneM4xpJEO', now() - interval '12 days', now() - interval '5 days'),
    ('david', '$2a$10$3cB6/PFsB9hTEbpQw/ptLuGic6PkY/FhbVbljh8NtHJ8y1lbTx1TW', now() - interval '3 days',  now() - interval '3 days');

-- Duos : alice + bob, alice + chloe, bob + david
INSERT INTO duos (first_player_id, second_player_id, creation_date)
SELECT least(a.player_id, b.player_id), greatest(a.player_id, b.player_id),
       now() - v.age
FROM (VALUES ('alice', 'bob',   interval '20 days'),
             ('alice', 'chloe', interval '12 days'),
             ('bob',   'david', interval '3 days')) AS v (nickname_1, nickname_2, age)
JOIN players a ON a.nickname = v.nickname_1
JOIN players b ON b.nickname = v.nickname_2
ORDER BY 1, 2;

-- Réussites, dans l'ordre chronologique (le trigger refuse un niveau non débloqué).
-- past = pseudo du joueur qui jouait le passé.
--   alice + bob   : tout le monde 1 (le niveau 1 deux fois) et le premier niveau du monde 2
--   alice + chloe : les deux premiers niveaux
--   bob + david   : le premier niveau
INSERT INTO completions (duo_id, level_id, past_player_id, time_ms, creation_date)
SELECT d.duo_id,
       l.level_id,
       p.player_id,
       v.time_ms,
       now() - v.ago
FROM (VALUES
    ('alice', 'bob',   1, 1, 'alice', 112300, interval '19 days'),
    ('alice', 'bob',   1, 2, 'bob',   140250, interval '18 days'),
    ('alice', 'bob',   1, 1, 'bob',    95400, interval '15 days'),
    ('alice', 'bob',   1, 3, 'alice', 201800, interval '10 days'),
    ('alice', 'bob',   2, 1, 'alice', 188000, interval '2 days'),
    ('alice', 'chloe', 1, 1, 'chloe', 120300, interval '11 days'),
    ('alice', 'chloe', 1, 2, 'alice', 133900, interval '6 days'),
    ('bob',   'david', 1, 1, 'david',  95400, interval '3 days')
) AS v (nickname_1, nickname_2, world_display_order, level_number, past, time_ms, ago)
JOIN players a ON a.nickname = v.nickname_1
JOIN players b ON b.nickname = v.nickname_2
JOIN players p ON p.nickname = v.past
JOIN duos d    ON d.first_player_id = least(a.player_id, b.player_id)
              AND d.second_player_id = greatest(a.player_id, b.player_id)
JOIN worlds w  ON w.display_order = v.world_display_order
JOIN levels l  ON l.world_id = w.world_id AND l.level_number = v.level_number
ORDER BY v.ago DESC;

COMMIT;
