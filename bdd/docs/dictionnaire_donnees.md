# Dictionnaire des données

Base `jeu`, PostgreSQL 16. Première partie : le dictionnaire des données au format du cours (étape 1 de la méthode de conception). Deuxième partie : le détail de chaque table du MPD, généré à partir de la base créée par `schema.sql` (les descriptions sont celles des `COMMENT ON` du script).

## 1. Dictionnaire des données

**Nature des données** (cours de conception) :

- **persistant** : une donnée par élément, stockée dans la base ;
- **persistant calculé** : calculée une fois puis stockée (identifiants attribués par la base, empreinte du mot de passe) ;
- **calculé** : déduit des autres données, jamais stocké ; la règle de calcul est donnée et le calcul est fait par une vue ;
- **saisie** : tapée à l'écran, jamais stockée ;
- **paramètre** : une donnée pour toute la base. Le jeu n'en a pas : les seules constantes (3 à 20 caractères pour un pseudo, 2 joueurs par duo) sont des règles fixes, vérifiées par la structure et les contraintes `CHECK`.

Types : entier, C.C. (chaîne de caractères, longueur maximale entre parenthèses), date + heure, oui / non.

### Données stockées

| Nom | Description | Nature | Justification | Type | Règle | Dans le MPD |
|---|---|---|---|---|---|---|
| id_joueur | Numéro identifiant un joueur | persistant calculé | 1 par joueur | entier | attribué par la base : numéro précédent + 1 | `players.player_id` |
| pseudo | Nom choisi par le joueur | persistant | 1 par joueur | C.C. (20) | 3 à 20 caractères, pas d'espace autour, unique sans tenir compte des majuscules (RG1) | `players.nickname` |
| mdp_hash | Empreinte du mot de passe | persistant calculé | 1 par joueur | C.C. (100) | hash bcrypt de mot_de_passe, calculé par l'API ; la base refuse toute autre valeur (RG2) | `players.password_hash` |
| date_inscription | Date de la première connexion du joueur | persistant | 1 par joueur | date + heure | date de création de la ligne (RG16) | `players.creation_date` |
| date_derniere_connexion | Date de la dernière connexion du joueur | persistant | 1 par joueur | date + heure | mise à jour à chaque connexion, jamais avant l'inscription (RG15) | `players.last_login_date` |
| id_duo | Numéro identifiant un duo | persistant calculé | 1 par duo | entier | attribué par la base : numéro précédent + 1 | `duos.duo_id` |
| id_premier_joueur | Joueur du duo qui a le plus petit numéro | persistant | 1 par duo | entier | joueur existant, plus petit que id_second_joueur (RG3, RG4) | `duos.first_player_id` |
| id_second_joueur | Joueur du duo qui a le plus grand numéro | persistant | 1 par duo | entier | joueur existant ; une paire de joueurs ne forme qu'un duo (RG3, RG4) | `duos.second_player_id` |
| date_creation | Date de la première partie jouée par le duo | persistant | 1 par duo | date + heure | date de création de la ligne (RG16) | `duos.creation_date` |
| id_monde | Numéro identifiant un monde | persistant calculé | 1 par monde | entier | attribué par la base : numéro précédent + 1 | `worlds.world_id` |
| nom_monde | Nom affiché du monde | persistant | 1 par monde | C.C. (50) | unique | `worlds.world_name` |
| ordre_affichage | Position du monde dans le jeu | persistant | 1 par monde | entier | strictement positif, unique (RG5) | `worlds.display_order` |
| id_niveau | Numéro identifiant un niveau | persistant calculé | 1 par niveau | entier | attribué par la base : numéro précédent + 1 | `levels.level_id` |
| numero_niveau | Position du niveau dans son monde | persistant | 1 par niveau | entier | strictement positif, unique dans le monde (RG5) | `levels.level_number` |
| nom_niveau | Nom affiché du niveau | persistant | 1 par niveau | C.C. (100) |  | `levels.level_name` |
| code_scene | Nom de la scène Godot du niveau | persistant | 1 par niveau | C.C. (100) | unique (RG5) | `levels.scene_code` |
| id_reussite | Numéro identifiant une réussite | persistant calculé | 1 par réussite | entier | attribué par la base : numéro précédent + 1 | `completions.completion_id` |
| id_joueur_passe | Joueur du duo qui jouait le passé | persistant | 1 par réussite | entier | fait partie du duo de la réussite (RG10) | `completions.past_player_id` |
| temps_ms | Temps mis pour réussir le niveau | persistant | 1 par réussite | entier (ms) | strictement positif (RG9) | `completions.time_ms` |
| date_reussite | Date et heure de la réussite | persistant | 1 par réussite | date + heure | date de création de la ligne (RG16) | `completions.creation_date` |

### Données calculées (non stockées)

| Nom | Description | Nature | Justification | Type | Règle | Dans le MPD |
|---|---|---|---|---|---|---|
| id_joueur_present | Joueur du duo qui jouait le présent | calculé | 1 par réussite | entier | l'autre joueur du duo (RG10) | `completion_history_v` |
| niveau_precedent | Niveau qui précède dans l'ordre du jeu | calculé | 1 par niveau | entier | niveau d'avant dans l'ordre (monde, numéro) ; aucun pour le premier | `ordered_levels_v` |
| niveau_debloque | Le niveau est accessible au duo | calculé | 1 par duo et par niveau | oui / non | premier niveau du jeu, ou niveau précédent réussi (RG6) | `unlocked_levels_v` |
| niveau_termine | Le duo a déjà réussi le niveau | calculé | 1 par duo et par niveau | oui / non (Y / N) | Y s'il existe au moins une réussite | `unlocked_levels_v.completed_flag` |
| meilleur_temps_ms | Meilleur temps du duo sur le niveau | calculé | 1 par duo et par niveau | entier (ms) | MIN(temps_ms) (RG8) | `best_times_v` |
| nb_reussites | Nombre de réussites du duo sur le niveau | calculé | 1 par duo et par niveau | entier | COUNT des réussites (RG8) | `best_times_v` |
| date_premiere_reussite | Date de la première réussite du duo sur le niveau | calculé | 1 par duo et par niveau | date + heure | MIN(date_reussite) | `best_times_v` |
| rang_niveau | Rang du duo au classement du niveau | calculé | 1 par duo et par niveau | entier | RANK() par meilleur temps, ex aequo au même rang (RG13) | `level_rankings_v` |
| nb_niveaux_reussis | Nombre de niveaux réussis par le duo | calculé | 1 par duo | entier | COUNT des niveaux qui ont un meilleur temps (RG14) | `duo_progress_v` |
| nb_niveaux_total | Nombre de niveaux du jeu | calculé | 1 pour toute la base | entier | COUNT des niveaux | `duo_progress_v` |
| temps_total_ms | Total des meilleurs temps du duo | calculé | 1 par duo | entier (ms) | SUM(meilleur_temps_ms) (RG14) | `duo_progress_v` |
| rang_general | Rang du duo au classement général | calculé | 1 par duo | entier | RANK() par niveaux réussis puis temps total (RG14) | `duo_progress_v` |

### Données saisies (non stockées)

| Nom | Description | Nature | Justification | Type | Règle | Dans le MPD |
|---|---|---|---|---|---|---|
| mot_de_passe | Mot de passe tapé par le joueur | saisie |  | C.C. | jamais stocké en clair (RG2) | non stocké |

### Colonnes d'audit (règle 2.6 du cours R4.03)

Présentes dans chaque table du MPD et remplies par le trigger `set_audit_columns()`. `date_inscription`, `date_creation` et `date_reussite` ne sont pas des colonnes à part : ce sont les `creation_date` de `players`, `duos` et `completions` (pas de redondance).

| Colonne | Description | Type | Alimentée à l'INSERT | Mise à jour à l'UPDATE |
|---|---|---|---|---|
| `creation_date` | Date de création de la ligne | Date + heure | Oui | Non |
| `created_by` | Clé étrangère vers le joueur qui a créé la ligne (vide : système) | Numérique | Oui | Non |
| `last_modification_date` | Date de dernière modification de la ligne | Date + heure | Oui, initialisée par creation_date | Oui |
| `last_modified_by` | Clé étrangère vers le joueur qui a modifié la ligne en dernier (vide : système) | Numérique | Oui, initialisée par created_by | Oui |

## 2. Détail des tables (MPD)

Conventions (cours R4.03) : tables en anglais au pluriel, colonnes au singulier ; clé primaire en première colonne, `BIGINT` attribué par la base (`GENERATED ALWAYS AS IDENTITY`), nommée `<table au singulier>_id` ; clé étrangère du même nom et du même type que la clé visée, précédée du rôle quand une table vise deux fois la même table ; dates en `TIMESTAMPTZ` ; temps en millisecondes ; vues suffixées `_v` ; colonnes oui / non suffixées `_flag` (`Y` ou `N`) ; contraintes nommées `pk_` (clé primaire), `fk_` (clé étrangère), `uq_` (unicité), `ck_` (vérification), index `ix_`.

### players

Joueurs, reconnus par leur pseudo d'une partie à l'autre.

| Colonne | Type | Obligatoire | Valeur par défaut | Clé | Description |
|---|---|---|---|---|---|
| `player_id` | BIGINT | oui | attribuée par la base | PK | Identifiant du joueur, attribué par la base. |
| `nickname` | VARCHAR(20) | oui |  |  | Pseudo du joueur, 3 à 20 caractères, sans espace au début ni à la fin. Unique sans tenir compte des majuscules. |
| `password_hash` | VARCHAR(100) | oui |  |  | Empreinte (hash bcrypt) du mot de passe, calculée par l'API. Obligatoire. Le mot de passe en clair n'est jamais stocké. |
| `last_login_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière connexion, mise à jour par connect_player. |
| `creation_date` | TIMESTAMPTZ | oui | `now()` |  | Date d'inscription du joueur (colonne d'audit). |
| `created_by` | BIGINT | non |  | FK | Joueur qui a créé la ligne, vide si c'est le système (colonne d'audit). |
| `last_modification_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière modification, égale à la création tant que la ligne n'a pas été modifiée (colonne d'audit). |
| `last_modified_by` | BIGINT | non |  | FK | Joueur qui a modifié la ligne en dernier, vide si c'est le système (colonne d'audit). |

Contraintes, index et triggers :

- `pk_players` : `PRIMARY KEY (player_id)`
- `fk_players_created_by` : `FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_players_last_modified_by` : `FOREIGN KEY (last_modified_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `ck_players_audit_dates` : `CHECK ((last_modification_date >= creation_date))`
- `ck_players_last_login` : `CHECK ((last_login_date >= creation_date))`
- `ck_players_nickname` : `CHECK (((char_length(nickname) >= 3) AND (nickname = btrim(nickname))))`
- `ck_players_password_hash` : `CHECK (((password_hash) ~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$'))`
- `uq_players_nickname` : index unique sur `(lower(nickname))`
- `trg_players_audit` : trigger, exécute `set_audit_columns()`

### duos

Paires de joueurs qui jouent ensemble. La progression appartient au duo.

| Colonne | Type | Obligatoire | Valeur par défaut | Clé | Description |
|---|---|---|---|---|---|
| `duo_id` | BIGINT | oui | attribuée par la base | PK | Identifiant du duo, attribué par la base. |
| `first_player_id` | BIGINT | oui |  | FK | Joueur du duo qui a le plus petit identifiant. |
| `second_player_id` | BIGINT | oui |  | FK | Joueur du duo qui a le plus grand identifiant. |
| `creation_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la première partie jouée ensemble (colonne d'audit). |
| `created_by` | BIGINT | non |  | FK | Joueur qui a créé la ligne, vide si c'est le système (colonne d'audit). |
| `last_modification_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière modification, égale à la création tant que la ligne n'a pas été modifiée (colonne d'audit). |
| `last_modified_by` | BIGINT | non |  | FK | Joueur qui a modifié la ligne en dernier, vide si c'est le système (colonne d'audit). |

Contraintes, index et triggers :

- `pk_duos` : `PRIMARY KEY (duo_id)`
- `fk_duos_created_by` : `FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_duos_first_player` : `FOREIGN KEY (first_player_id) REFERENCES players(player_id) ON DELETE CASCADE`
- `fk_duos_last_modified_by` : `FOREIGN KEY (last_modified_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_duos_second_player` : `FOREIGN KEY (second_player_id) REFERENCES players(player_id) ON DELETE CASCADE`
- `uq_duos_players` : `UNIQUE (first_player_id, second_player_id)`
- `ck_duos_audit_dates` : `CHECK ((last_modification_date >= creation_date))`
- `ck_duos_player_order` : `CHECK ((first_player_id < second_player_id))`
- `ix_duos_second_player` : index sur `(second_player_id)`
- `trg_duos_audit` : trigger, exécute `set_audit_columns()`

### worlds

Mondes : groupes de niveaux (environ 5 par monde), joués dans l'ordre.

| Colonne | Type | Obligatoire | Valeur par défaut | Clé | Description |
|---|---|---|---|---|---|
| `world_id` | BIGINT | oui | attribuée par la base | PK | Identifiant du monde, attribué par la base. |
| `world_name` | VARCHAR(50) | oui |  |  | Nom affiché du monde. |
| `display_order` | SMALLINT | oui |  |  | Position du monde dans le jeu (1 = premier monde). |
| `creation_date` | TIMESTAMPTZ | oui | `now()` |  | Date de création de la ligne (colonne d'audit). |
| `created_by` | BIGINT | non |  | FK | Joueur qui a créé la ligne, vide si c'est le système (colonne d'audit). |
| `last_modification_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière modification, égale à la création tant que la ligne n'a pas été modifiée (colonne d'audit). |
| `last_modified_by` | BIGINT | non |  | FK | Joueur qui a modifié la ligne en dernier, vide si c'est le système (colonne d'audit). |

Contraintes, index et triggers :

- `pk_worlds` : `PRIMARY KEY (world_id)`
- `fk_worlds_created_by` : `FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_worlds_last_modified_by` : `FOREIGN KEY (last_modified_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `uq_worlds_display_order` : `UNIQUE (display_order)`
- `uq_worlds_name` : `UNIQUE (world_name)`
- `ck_worlds_audit_dates` : `CHECK ((last_modification_date >= creation_date))`
- `ck_worlds_display_order` : `CHECK ((display_order > 0))`
- `trg_worlds_audit` : trigger, exécute `set_audit_columns()`

### levels

Niveaux du jeu. Le contenu est une scène Godot, la base n'en garde que la référence.

| Colonne | Type | Obligatoire | Valeur par défaut | Clé | Description |
|---|---|---|---|---|---|
| `level_id` | BIGINT | oui | attribuée par la base | PK | Identifiant du niveau, attribué par la base. |
| `world_id` | BIGINT | oui |  | FK | Monde auquel appartient le niveau. |
| `level_number` | SMALLINT | oui |  |  | Position du niveau dans son monde (1 = premier niveau du monde). |
| `level_name` | VARCHAR(100) | oui |  |  | Nom affiché du niveau. |
| `scene_code` | VARCHAR(100) | oui |  |  | Nom de la scène Godot du niveau, utilisé par le jeu pour désigner le niveau. |
| `creation_date` | TIMESTAMPTZ | oui | `now()` |  | Date de création de la ligne (colonne d'audit). |
| `created_by` | BIGINT | non |  | FK | Joueur qui a créé la ligne, vide si c'est le système (colonne d'audit). |
| `last_modification_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière modification, égale à la création tant que la ligne n'a pas été modifiée (colonne d'audit). |
| `last_modified_by` | BIGINT | non |  | FK | Joueur qui a modifié la ligne en dernier, vide si c'est le système (colonne d'audit). |

Contraintes, index et triggers :

- `pk_levels` : `PRIMARY KEY (level_id)`
- `fk_levels_created_by` : `FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_levels_last_modified_by` : `FOREIGN KEY (last_modified_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_levels_world` : `FOREIGN KEY (world_id) REFERENCES worlds(world_id) ON DELETE RESTRICT`
- `uq_levels_scene_code` : `UNIQUE (scene_code)`
- `uq_levels_world_number` : `UNIQUE (world_id, level_number)`
- `ck_levels_audit_dates` : `CHECK ((last_modification_date >= creation_date))`
- `ck_levels_number` : `CHECK ((level_number > 0))`
- `trg_levels_audit` : trigger, exécute `set_audit_columns()`

### completions

Niveaux réussis par les duos. Toutes les réussites sont gardées.

| Colonne | Type | Obligatoire | Valeur par défaut | Clé | Description |
|---|---|---|---|---|---|
| `completion_id` | BIGINT | oui | attribuée par la base | PK | Identifiant de la réussite, attribué par la base. |
| `duo_id` | BIGINT | oui |  | FK | Duo qui a réussi le niveau. |
| `past_player_id` | BIGINT | oui |  | FK | Joueur du duo qui jouait le passé ; l'autre joueur du duo jouait le présent. |
| `level_id` | BIGINT | oui |  | FK | Niveau réussi. |
| `time_ms` | INTEGER | oui |  |  | Temps mis pour réussir le niveau, en millisecondes. |
| `creation_date` | TIMESTAMPTZ | oui | `now()` |  | Date et heure de la réussite (colonne d'audit). |
| `created_by` | BIGINT | non |  | FK | Joueur qui a créé la ligne, vide si c'est le système (colonne d'audit). |
| `last_modification_date` | TIMESTAMPTZ | oui | `now()` |  | Date de la dernière modification, égale à la création tant que la ligne n'a pas été modifiée (colonne d'audit). |
| `last_modified_by` | BIGINT | non |  | FK | Joueur qui a modifié la ligne en dernier, vide si c'est le système (colonne d'audit). |

Contraintes, index et triggers :

- `pk_completions` : `PRIMARY KEY (completion_id)`
- `fk_completions_created_by` : `FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_completions_duo` : `FOREIGN KEY (duo_id) REFERENCES duos(duo_id) ON DELETE CASCADE`
- `fk_completions_last_modified_by` : `FOREIGN KEY (last_modified_by) REFERENCES players(player_id) ON DELETE SET NULL`
- `fk_completions_level` : `FOREIGN KEY (level_id) REFERENCES levels(level_id) ON DELETE RESTRICT`
- `fk_completions_past_player` : `FOREIGN KEY (past_player_id) REFERENCES players(player_id) ON DELETE CASCADE`
- `ck_completions_audit_dates` : `CHECK ((last_modification_date >= creation_date))`
- `ck_completions_time` : `CHECK ((time_ms > 0))`
- `ix_completions_duo_level` : index sur `(duo_id, level_id, time_ms)`
- `ix_completions_level` : index sur `(level_id)`
- `ix_completions_past_player` : index sur `(past_player_id)`
- `trg_completions_audit` : trigger, exécute `set_audit_columns()`
- `trg_completions_level_unlocked` : trigger, exécute `check_level_unlocked()`
- `trg_completions_past_player` : trigger, exécute `check_past_player()`

## 3. Vues

### ordered_levels_v

Niveaux dans l'ordre du jeu, avec le niveau qui précède chacun.

Colonnes : `level_id` (BIGINT), `world_id` (BIGINT), `world_name` (VARCHAR(50)), `world_display_order` (SMALLINT), `level_number` (SMALLINT), `level_name` (VARCHAR(100)), `scene_code` (VARCHAR(100)), `previous_level_id` (BIGINT).

### best_times_v

Meilleur temps, nombre de réussites et première réussite de chaque duo sur chaque niveau.

Colonnes : `duo_id` (BIGINT), `level_id` (BIGINT), `best_time_ms` (INTEGER), `completion_count` (BIGINT), `first_completion_date` (TIMESTAMPTZ).

### unlocked_levels_v

Niveaux accessibles par chaque duo, réussis ou non.

Colonnes : `duo_id` (BIGINT), `level_id` (BIGINT), `world_id` (BIGINT), `world_name` (VARCHAR(50)), `world_display_order` (SMALLINT), `level_number` (SMALLINT), `level_name` (VARCHAR(100)), `scene_code` (VARCHAR(100)), `completed_flag` (VARCHAR(1)), `best_time_ms` (INTEGER), `completion_count` (BIGINT).

### level_rankings_v

Classement des duos sur chaque niveau, par meilleur temps.

Colonnes : `level_id` (BIGINT), `scene_code` (VARCHAR(100)), `ranking` (BIGINT), `duo_id` (BIGINT), `first_player_nickname` (VARCHAR(20)), `second_player_nickname` (VARCHAR(20)), `best_time_ms` (INTEGER), `completion_count` (BIGINT).

### duo_progress_v

Progression de chaque duo et classement général.

Colonnes : `ranking` (BIGINT), `duo_id` (BIGINT), `first_player_nickname` (VARCHAR(20)), `second_player_nickname` (VARCHAR(20)), `completed_level_count` (BIGINT), `total_level_count` (BIGINT), `total_time_ms` (BIGINT).

### completion_history_v

Réussites avec le joueur du passé et le joueur du présent.

Colonnes : `completion_id` (BIGINT), `completion_date` (TIMESTAMPTZ), `duo_id` (BIGINT), `level_id` (BIGINT), `level_name` (VARCHAR(100)), `past_player_nickname` (VARCHAR(20)), `present_player_nickname` (VARCHAR(20)), `time_ms` (INTEGER).

## 4. Fonctions

| Fonction | Renvoie | Rôle |
|---|---|---|
| `check_level_unlocked()` | trigger | Refuse une réussite sur un niveau que le duo n'a pas encore débloqué. |
| `check_past_player()` | trigger | Refuse une réussite dont le joueur du passé ne fait pas partie du duo. |
| `connect_player(p_nickname VARCHAR)` | BIGINT | Connecte un joueur existant (mot de passe déjà vérifié par l'API) : renvoie son identifiant et met à jour sa dernière connexion. |
| `get_duo(p_player_1 BIGINT, p_player_2 BIGINT)` | BIGINT | Renvoie l'identifiant du duo formé par deux joueurs, créé s'il n'existe pas. |
| `get_player_credentials(p_nickname VARCHAR)` | TABLE(player_id BIGINT, password_hash VARCHAR) | Renvoie l'identifiant et l'empreinte du mot de passe d'un joueur, pour que l'API vérifie le mot de passe. |
| `record_completion(p_duo_id BIGINT, p_scene_code VARCHAR, p_time_ms INTEGER, p_past_player_id BIGINT)` | INTEGER | Enregistre une réussite et renvoie le meilleur temps du duo sur ce niveau. |
| `register_player(p_nickname VARCHAR, p_password_hash VARCHAR)` | BIGINT | Crée un compte (pseudo + empreinte bcrypt du mot de passe) et renvoie l'identifiant du joueur. |
| `set_audit_columns()` | trigger | Remplit les colonnes d'audit à l'insertion et à la modification d'une ligne. |

