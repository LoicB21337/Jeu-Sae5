-- =====================================================================
-- Mondes et niveaux du jeu
--
-- À lancer sur la VM services, après schema.sql :
--   psql -U jeu -d jeu -f donnees_reference.sql
--
-- Peut être relancé sans risque : un monde ou un niveau déjà présent
-- n'est pas recréé.
--
-- scene_code : nom que le jeu envoie à l'API à la fin du niveau. Dans
-- Godot, chaque niveau a deux scènes, world_xxx_past et world_xxx_present.
-- 3 niveaux par monde, la numérotation des scènes continue d'un monde à
-- l'autre (monde 2 niveau 1 = world_four).
--
-- Les noms affichés (Monde 1, Niveau 1...) sont provisoires.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

INSERT INTO worlds (world_name, display_order) VALUES
    ('Monde 1', 1),
    ('Monde 2', 2),
    ('Monde 3', 3)
ON CONFLICT DO NOTHING;

INSERT INTO levels (world_id, level_number, level_name, scene_code)
SELECT w.world_id, v.level_number, v.level_name, v.scene_code
FROM (VALUES
    (1, 1, 'Niveau 1', 'world_one'),
    (1, 2, 'Niveau 2', 'world_two'),
    (1, 3, 'Niveau 3', 'world_three'),
    (2, 1, 'Niveau 1', 'world_four'),
    (2, 2, 'Niveau 2', 'world_five'),
    (2, 3, 'Niveau 3', 'world_six'),
    (3, 1, 'Niveau 1', 'world_seven'),
    (3, 2, 'Niveau 2', 'world_eight'),
    (3, 3, 'Niveau 3', 'world_nine')
) AS v (display_order, level_number, level_name, scene_code)
JOIN worlds w ON w.display_order = v.display_order
ORDER BY v.display_order, v.level_number
ON CONFLICT DO NOTHING;

COMMIT;
