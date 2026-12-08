-- =====================================================================
-- Migration 001 : passage à la version 2 du schéma
--
-- Ce qui change par rapport aux versions précédentes :
--   - l'historique des salles (table partie et vue sessions, ou table
--     sessions du schéma d'exemple) sort de la base : l'API l'écrit
--     maintenant dans un fichier de logs ;
--   - les niveaux sont rangés par monde ;
--   - chaque réussite est gardée (temps en millisecondes, date, joueur
--     qui jouait le passé) au lieu du seul meilleur temps ;
--   - les tables suivent les règles de nommage du cours R4.03 (anglais,
--     pluriel, clés <table>_id) et ont des colonnes d'audit.
--
-- ATTENTION : supprime toutes les tables du jeu et leurs données.
-- À lancer une seule fois, tant que la base ne contient pas de vraies
-- données de joueurs, puis relancer schema.sql (ou deploy.sh).
--
--   psql -U jeu -d jeu -f migrations/001_passage_v2.sql
-- =====================================================================

\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

-- sessions est une vue en version 1, une table dans le schéma d'exemple.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_views
               WHERE schemaname = current_schema() AND viewname = 'sessions') THEN
        DROP VIEW sessions;
    END IF;
END $$;

-- Anciennes vues (noms en français)
DROP VIEW IF EXISTS niveau_debloque, v_historique, v_progression, v_classement,
                    v_niveau_debloque, v_meilleur_temps, v_niveau_ordonne;

-- Anciennes tables (noms en français), avec leurs triggers
DROP TABLE IF EXISTS sessions, partie, niveau_termine, reussite,
                     niveau, monde, duo, joueur CASCADE;

-- Anciennes fonctions
DROP FUNCTION IF EXISTS connecter_joueur(VARCHAR),
                        obtenir_duo(INTEGER, INTEGER),
                        enregistrer_niveau_termine(INTEGER, VARCHAR, INTEGER),
                        enregistrer_reussite(INTEGER, VARCHAR, INTEGER, INTEGER),
                        verifier_niveau_debloque() CASCADE;

COMMIT;
