# Base de données du jeu coopératif temporel (SAÉ S5)

Base PostgreSQL 16 du jeu : joueurs, duos, mondes et niveaux, et chaque niveau réussi par un duo (temps, date, joueur qui jouait le passé). Le meilleur temps, les niveaux débloqués, la progression et les classements en sont déduits.

Elle est installée sur la VM « services » et n'est utilisée que par l'API Node.js. La conception (méthode, règles de gestion, dictionnaire des données, dépendances fonctionnelles, MCD, MLD, règles du cours R4.03 appliquées) est décrite dans [`docs/conception.md`](docs/conception.md).

## Contenu

```
bdd/
├── schema.sql                  structure de la base (MPD), relancée à chaque déploiement
├── donnees_reference.sql       mondes et niveaux du jeu (installés sur la VM)
├── donnees_test.sql            jeu de données de test (local uniquement)
├── migrations/
│   └── 001_passage_v2.sql      passage d'une base créée avec une version précédente
├── tests/
│   └── tests.sql               72 tests : structure, règles du cours R4.03, règles de gestion
├── scripts/                    lancer, tester, réinitialiser, arrêter la base locale (Mac)
├── docker-compose.yml          PostgreSQL 16 en local
├── .env.example                modèle du fichier .env (mot de passe local)
└── docs/
    ├── conception.md           méthode, règles de gestion, DF, MCD, MLD, règles R4.03, choix techniques
    ├── dictionnaire_donnees.md dictionnaire des données (format du cours) et détail de chaque table
    ├── utilisation_api.md      requêtes à utiliser dans l'API, colonnes d'audit, erreurs à gérer
    ├── graphe_df.png, .svg     graphe des dépendances fonctionnelles (source : graphe_df.dot, Graphviz)
    ├── mcd.png, mcd.svg        MCD (source : mcd.mcd, Mocodo)
    ├── mld.png, mld.svg        MLD, données du métier (source : mld.dot, Graphviz)
    ├── mpd.png, mpd.svg        MPD, toutes les colonnes dont l'audit (source : mpd.dot, Graphviz)
    └── slides/                 MCD, zooms du MCD et MLD en grand, pour les slides
```

## Lancer la base en local

Avec pgAdmin, sans Docker : créer une base, ouvrir un PSQL Tool dessus, puis lancer `\i schema.sql` et `\i donnees_test.sql` (chemins complets).

Les joueurs de test (alice, bob, chloe, david) ont tous le mot de passe `motdepasse` ; la base n'en garde que l'empreinte bcrypt.

Avec Docker Desktop, sur Mac : double-cliquer sur `scripts/lancer_bdd.command`. Le script crée le fichier `.env` avec un mot de passe aléatoire, démarre PostgreSQL, applique `schema.sql` puis `donnees_test.sql`, et affiche les informations de connexion.

En ligne de commande :

```bash
cp .env.example .env               # puis choisir un mot de passe
docker compose up -d --wait
docker compose exec postgres psql -U jeu -d jeu
```

Exemples de requêtes :

```sql
SELECT * FROM unlocked_levels_v ORDER BY duo_id, world_display_order, level_number;
SELECT * FROM level_rankings_v ORDER BY level_id, ranking;
SELECT * FROM duo_progress_v ORDER BY ranking;
SELECT * FROM completion_history_v ORDER BY completion_date;
```

Après une modification de `schema.sql`, recréer la base locale : `scripts/reinitialiser_bdd.command` (ou `docker compose down -v` puis `docker compose up -d --wait`).

## Tester

`scripts/tester_bdd.command`, ou :

```bash
docker compose exec -T postgres psql -U jeu -d jeu -f /tests/tests.sql
```

Chaque test affiche `OK` ou `ECHEC`. Les tests travaillent dans une transaction annulée à la fin : la base n'est pas modifiée.

## Déployer sur la VM

Le script `deploy.sh` copie automatiquement `bdd/schema.sql`, `bdd/migrations/001_passage_v2.sql` et `bdd/donnees_reference.sql` dans le build de la VM services, puis les exécute dans cet ordre à chaque déploiement. La migration est sans effet si elle est déjà passée ; le schéma et les données de référence sont idempotents.

`donnees_test.sql` ne doit jamais être exécuté sur la VM.

## Conventions (cours R4.03)

- Tables en anglais, au pluriel ; colonnes au singulier.
- Clé primaire en première colonne : `BIGINT` auto-incrémenté nommé `<table au singulier>_id`. Clé étrangère du même nom et du même type, précédée du rôle si une table vise deux fois la même table (`first_player_id`, `past_player_id`).
- Colonnes d'audit dans chaque table : `creation_date`, `created_by`, `last_modification_date`, `last_modified_by`, remplies par trigger.
- Aucune donnée calculée stockée : vues suffixées `_v`, colonnes oui / non suffixées `_flag` (`Y` ou `N`).
- Contraintes nommées : `pk_` clé primaire, `fk_` clé étrangère, `uq_` unicité, `ck_` vérification, `ix_` index.
- Dates en `TIMESTAMPTZ`, temps en millisecondes.
- Tout changement de structure d'une table existante passe par un nouveau fichier dans `migrations/`.
