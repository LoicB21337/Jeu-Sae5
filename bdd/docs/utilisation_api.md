# Utilisation de la base par l'API

Ce document s'adresse à ceux qui écrivent l'API (VM services). La connexion se fait avec les paramètres de `config.env` (base `jeu`, utilisateur `jeu`, hôte `127.0.0.1`).

Toujours passer les valeurs en paramètres (`$1`, `$2`…), jamais en les collant dans la chaîne SQL : c'est ce qui protège contre l'injection SQL.

Les noms suivent les règles du cours R4.03 : tables en anglais au pluriel (`players`, `duos`, `worlds`, `levels`, `completions`), clés `<table au singulier>_id`, vues suffixées de `_v`.

## Écrire

| Quand | Requête | Résultat |
|---|---|---|
| Un joueur se connecte avec son pseudo | `SELECT connect_player($1) AS player_id` | Identifiant du joueur, créé s'il n'existe pas. Met à jour sa date de dernière connexion |
| Deux joueurs sont dans la même salle | `SELECT get_duo($1, $2) AS duo_id` | Identifiant du duo, créé s'il n'existe pas. L'ordre des deux joueurs n'a pas d'importance |
| Le duo réussit un niveau | `SELECT record_completion($1, $2, $3, $4) AS best_time_ms` | Paramètres : id du duo, nom de la scène Godot, temps en millisecondes, id du joueur qui jouait le passé. Renvoie le meilleur temps du duo sur ce niveau |

Un niveau interrompu (déconnexion, abandon) ne doit pas être envoyé.

## Colonnes d'audit : dire quel joueur fait l'action

Chaque table a quatre colonnes d'audit (`creation_date`, `created_by`, `last_modification_date`, `last_modified_by`), remplies automatiquement par un trigger. L'API n'a rien à écrire dedans.

Pour que `created_by` et `last_modified_by` indiquent le joueur qui a fait l'action, l'API le donne dans la même transaction que la requête :

```sql
BEGIN;
SELECT set_config('app.player_id', $1, true);   -- $1 = id du joueur, en texte
SELECT record_completion($2, $3, $4, $5);
COMMIT;
```

Sans cette ligne, les deux colonnes restent vides : la base considère que c'est le système qui a écrit. `connect_player` le fait elle-même pour le joueur qui se connecte.

## Lire

Niveaux accessibles par un duo, pour le menu de sélection :

```sql
SELECT world_name, level_number, level_name, scene_code, completed_flag, best_time_ms, completion_count
FROM unlocked_levels_v
WHERE duo_id = $1
ORDER BY world_display_order, level_number;
```

`completed_flag` vaut `Y` si le duo a déjà réussi le niveau, `N` sinon.

Dernier niveau débloqué par un duo, sous forme d'entier (1 = `world_one`, 6 = `world_six`). Tous les niveaux d'avant sont débloqués :

```sql
SELECT count(*) AS last_unlocked_level
FROM unlocked_levels_v
WHERE duo_id = $1;
```

Classement d'un niveau (10 meilleurs duos) :

```sql
SELECT ranking, first_player_nickname, second_player_nickname, best_time_ms
FROM level_rankings_v
WHERE scene_code = $1
ORDER BY ranking
LIMIT 10;
```

Classement général :

```sql
SELECT ranking, first_player_nickname, second_player_nickname,
       completed_level_count, total_level_count, total_time_ms
FROM duo_progress_v
ORDER BY ranking
LIMIT 10;
```

Dernières réussites d'un duo, avec qui jouait le passé et qui jouait le présent :

```sql
SELECT completion_date, level_name, past_player_nickname, present_player_nickname, time_ms
FROM completion_history_v
WHERE duo_id = $1
ORDER BY completion_date DESC
LIMIT 10;
```

## Exemple avec node-postgres (`pg`)

```js
const { rows } = await pool.query(
    'SELECT record_completion($1, $2, $3, $4) AS best_time_ms',
    [duoId, sceneCode, timeMs, pastPlayerId]
);
const bestTime = rows[0].best_time_ms;
```

Les identifiants sont des `BIGINT` : `pg` les renvoie sous forme de chaîne (`"12"`), ce qui ne pose pas de problème pour les renvoyer en paramètre.

## Erreurs à prévoir

La base refuse les données incohérentes. Le code de l'erreur est dans `err.code` :

| Code | Signification |
|---|---|
| `23514` | Règle non respectée : niveau pas encore débloqué, pseudo de moins de 3 caractères, duo d'un joueur avec lui-même, temps nul ou négatif, joueur du passé qui ne fait pas partie du duo |
| `23502` | Valeur obligatoire manquante (par exemple le joueur du passé) |
| `22001` | Pseudo de plus de 20 caractères |
| `23503` | Joueur ou duo inexistant |
| `P0002` | Scène Godot inconnue (niveau absent de la table `levels`) |

## Historique des salles

L'historique des salles n'est pas en base (la table `sessions` n'existe plus). L'orchestrateur ne change pas : il continue d'envoyer chaque salle fermée à `POST /sessions`. Seule cette route de `services-api/server.js` change : au lieu de faire un `INSERT INTO sessions`, elle ajoute une ligne JSON à un fichier de logs, par exemple `logs/salles.log` (les routes `GET /sessions` et de statistiques lisent ce fichier, ou sont retirées) :

```json
{"code_salle": "K7QM", "port": 7778, "debut": "2026-11-25T14:02:11Z", "fin": "2026-11-25T14:22:11Z", "duree_s": 1200}
```

## Mise en place sur la VM

Dans cet ordre :

1. L'API n'utilise plus la table `sessions` : la route `POST /sessions` écrit dans le fichier de logs.
2. Sur la VM services, une seule fois : `psql -U jeu -d jeu -f migrations/001_passage_v2.sql`. Cette commande supprime l'ancienne structure et ses données (il n'y a pas encore de vraies données de joueurs).
3. Copier `schema.sql` à la place de `services-api/schema.sql`, puis lancer `deploy.sh` comme d'habitude.
4. Remplir les tables `worlds` et `levels` (2 mondes de 3 niveaux, de `world_one` à `world_six`) : `psql -U jeu -d jeu -f donnees_reference.sql`. Le fichier peut être relancé sans risque.
