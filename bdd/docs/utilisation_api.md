# Utilisation de la base par l'API

Ce document s'adresse à ceux qui écrivent l'API (VM services). La connexion se fait avec les paramètres de `config.env` (base `jeu`, utilisateur `jeu`, hôte `127.0.0.1`).

Toujours passer les valeurs en paramètres (`$1`, `$2`…), jamais en les collant dans la chaîne SQL : c'est ce qui protège contre l'injection SQL.

Les noms suivent les règles du cours R4.03 : tables en anglais au pluriel (`players`, `duos`, `worlds`, `levels`, `completions`), clés `<table au singulier>_id`, vues suffixées de `_v`.

## Comptes : inscription et connexion

Un compte, c'est un pseudo et un mot de passe. Le mot de passe en clair n'entre jamais dans la base : l'API calcule son empreinte avec bcrypt, et la base refuse tout ce qui n'est pas une empreinte bcrypt. Le mot de passe circule entre le jeu et l'API : ces routes doivent passer en HTTPS.

| Quand | Requête | Résultat |
|---|---|---|
| Un joueur crée son compte | `SELECT register_player($1, $2) AS player_id` | `$1` = pseudo, `$2` = `await bcrypt.hash(motDePasse, 10)`. Erreur `23505` si le pseudo est déjà pris, même avec d'autres majuscules |
| Un joueur se connecte | `SELECT player_id, password_hash FROM get_player_credentials($1)` | Aucune ligne si le pseudo n'existe pas. Sinon, l'API vérifie le mot de passe avec `bcrypt.compare(motDePasse, password_hash)` |
| Le mot de passe est bon | `SELECT connect_player($1) AS player_id` | Met à jour la date de dernière connexion. Ne crée jamais de compte : erreur `P0002` si le pseudo n'existe pas |

Pseudo inconnu ou mot de passe faux : la réponse est la même (« pseudo ou mot de passe incorrect »), pour ne pas dire quels pseudos existent.

Écrire directement `INSERT INTO players (nickname, password_hash)` et lire `players` fonctionne aussi : les mêmes contraintes s'appliquent.

## Écrire

| Quand | Requête | Résultat |
|---|---|---|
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

Sans cette ligne, les deux colonnes restent vides : la base considère que c'est le système qui a écrit. `register_player` et `connect_player` le font elles-mêmes pour le joueur qui s'inscrit ou se connecte.

## Lire

Niveaux accessibles par un duo, pour le menu de sélection :

```sql
SELECT world_name, level_number, level_name, scene_code, completed_flag, best_time_ms, completion_count
FROM unlocked_levels_v
WHERE duo_id = $1
ORDER BY world_display_order, level_number;
```

`completed_flag` vaut `Y` si le duo a déjà réussi le niveau, `N` sinon.

Dernier niveau débloqué par un duo, sous forme d'entier (1 = `world_one`, 9 = `world_nine`). Tous les niveaux d'avant sont débloqués :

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
| `23514` | Règle non respectée : niveau pas encore débloqué, pseudo de moins de 3 caractères, mot de passe qui n'est pas une empreinte bcrypt, duo d'un joueur avec lui-même, temps nul ou négatif, joueur du passé qui ne fait pas partie du duo |
| `23505` | Pseudo déjà pris |
| `23502` | Valeur obligatoire manquante (par exemple le mot de passe ou le joueur du passé) |
| `22001` | Pseudo de plus de 20 caractères |
| `23503` | Joueur ou duo inexistant |
| `P0002` | Scène Godot inconnue (niveau absent de la table `levels`), ou pseudo inconnu à la connexion |

## Historique des salles

L'historique des salles n'est pas en base (la table `sessions` n'existe plus). L'orchestrateur ne change pas : il continue d'envoyer chaque salle fermée à `POST /sessions`. Seule cette route de `services-api/server.js` change : au lieu de faire un `INSERT INTO sessions`, elle ajoute une ligne JSON à un fichier de logs, par exemple `logs/salles.log` (les routes `GET /sessions` et de statistiques lisent ce fichier, ou sont retirées) :

```json
{"code_salle": "K7QM", "port": 7778, "debut": "2026-11-25T14:02:11Z", "fin": "2026-11-25T14:22:11Z", "duree_s": 1200}
```

## Mise en place sur la VM

Dans cet ordre :

1. L'API n'utilise plus la table `sessions` : la route `POST /sessions` écrit dans le fichier de logs.
2. `deploy.sh` copie et exécute automatiquement, dans l'ordre, `migrations/001_passage_v2.sql` (sans effet si déjà passée), `schema.sql` et `donnees_reference.sql` (3 mondes de 3 niveaux, de `world_one` à `world_nine`). Ces fichiers sont idempotents : aucun lancement manuel n'est nécessaire.
