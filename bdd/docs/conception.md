# Conception de la base de données

Jeu coopératif temporel, SAÉ S5. Responsable base de données : Léo Cabaret-Maville.

## 1. Rôle de la base

La base garde ce qui doit rester d'une partie à l'autre : les joueurs, les duos qu'ils forment, les mondes et les niveaux du jeu, et chaque niveau réussi par un duo, avec son temps, sa date et le joueur qui jouait le passé. Le meilleur temps, les niveaux débloqués, la progression et les classements en sont déduits.

Elle est installée sur la VM « services ». Le jeu ne lui parle jamais directement :

```
Jeu Godot (x2) ──> VM jeu (orchestrateur, serveurs Godot) ──HTTP──> API Node.js ──> PostgreSQL
                                                                    └──── VM services ────┘
```

PostgreSQL n'accepte que les connexions venant de la VM services elle-même : seule l'API peut lire ou écrire dans la base.

**Ce que la base ne stocke pas, volontairement :**

| Donnée | Pourquoi | Où elle se trouve |
|---|---|---|
| L'état d'un niveau en cours (positions, objets, leviers…) | Un niveau interrompu (déconnexion, abandon) n'est pas validé : il n'y a rien à reprendre. | En mémoire, dans le serveur Godot de la salle |
| L'historique technique des salles (code, port, durée) | Ce n'est pas une donnée du jeu mais un journal du serveur. Il n'a aucun lien avec les joueurs ou les niveaux et sert seulement au débogage. | Fichier de logs écrit par l'API (voir `utilisation_api.md`) |

## 2. Méthode suivie

La conception suit la méthode ascendante du cours de conception (R2) et les règles de normalisation du cours R4.03 (*Qualité et au-delà du relationnel*) :

1. **Dictionnaire des données** : chaque donnée avec sa nature (persistante, calculée, saisie…), sa justification, son type et sa règle (section 4).
2. **Dépendances fonctionnelles** : couverture minimale et graphe des DF (section 5).
3. **MCD** : déduit du graphe, chaque clé donnant une entité (section 6).
4. **MLD** : passage au relationnel avec les règles du cours (section 7).
5. **MPD** : le script `schema.sql` pour PostgreSQL, qui applique les règles de nommage et les principes de base du cours R4.03 et ajoute les colonnes d'audit (section 8).
6. **Vérification** : formes normales (section 9) et tests automatiques de la structure et des règles (section 10).

## 3. Règles de gestion

| N° | Règle | Garantie par | Tests |
|---|---|---|---|
| RG1 | Un joueur est reconnu par son pseudo : obligatoire, 3 à 20 caractères, sans espace au début ni à la fin, unique sans tenir compte des majuscules (Alice = alice). | `NOT NULL`, `VARCHAR(20)`, `ck_players_nickname`, index unique `uq_players_nickname` sur `lower(nickname)` | 13 à 19 |
| RG2 | Un compte, c'est un pseudo et un mot de passe obligatoire. Seule l'empreinte bcrypt du mot de passe est stockée, jamais le mot de passe en clair. Un compte se crée à l'inscription ; la connexion n'en crée jamais. | `password_hash` `NOT NULL`, `ck_players_password_hash` (format bcrypt) ; `register_player`, `get_player_credentials`, `connect_player` (erreur « Joueur inconnu ») ; le hachage est fait par l'API | 20 à 26 |
| RG3 | Un duo est formé d'exactement deux joueurs différents, qui existent. | Deux clés étrangères obligatoires, `ck_duos_player_order` (premier < second implique premier ≠ second) | 27, 28 |
| RG4 | Deux joueurs forment au plus un duo, dans quelque ordre qu'on les donne. | `ck_duos_player_order` (le plus petit identifiant est toujours le premier) et `uq_duos_players` ; `get_duo` range les deux joueurs | 29 à 31 |
| RG5 | Un niveau appartient à un seul monde, dans lequel il a un numéro unique. Chaque niveau correspond à une scène Godot différente. Deux mondes n'ont pas la même position. | `fk_levels_world` obligatoire, `uq_levels_world_number`, `uq_levels_scene_code`, `uq_worlds_display_order` | 32 à 36 |
| RG6 | Les niveaux se jouent dans l'ordre. Sont débloqués pour un duo : le premier niveau du jeu, et chaque niveau dont le duo a réussi le précédent. Le premier niveau d'un monde suit le dernier niveau du monde précédent. La progression appartient au duo, pas à un joueur seul. | Vue `unlocked_levels_v`, calculée à partir des réussites | 37 à 41 |
| RG7 | Un duo ne peut réussir qu'un niveau débloqué. | Trigger `trg_completions_level_unlocked` | 42, 43 |
| RG8 | Chaque réussite est gardée. Le meilleur temps d'un duo sur un niveau est le plus petit de ses temps. | Une ligne de `completions` par réussite ; vue `best_times_v` | 44 à 46 |
| RG9 | Un temps est un nombre entier de millisecondes strictement positif. | `ck_completions_time` | 47, 48 |
| RG10 | Une réussite indique qui jouait le passé et qui jouait le présent. Le joueur du passé fait partie du duo ; l'autre joueur du duo jouait le présent. | Clé étrangère `past_player_id` obligatoire ; trigger `trg_completions_past_player` ; vue `completion_history_v` | 49 à 52 |
| RG11 | On n'enregistre une réussite que pour un niveau et un duo qui existent. | Clés étrangères ; erreurs « Niveau inconnu » et « Duo inconnu » dans `record_completion` | 53, 54 |
| RG12 | Supprimer un joueur supprime ses duos et leurs réussites. Un niveau déjà réussi, ou un monde qui contient des niveaux, ne peut pas être supprimé. | `ON DELETE CASCADE` (players → duos → completions), `ON DELETE RESTRICT` (levels, worlds) | 55 à 58 |
| RG13 | Chaque niveau a un classement des duos par meilleur temps. Un duo n'y apparaît qu'une fois ; deux duos ex aequo ont le même rang. | Vue `level_rankings_v` (fonction `RANK()`) | 59 à 61 |
| RG14 | Chaque duo a une progression (niveaux réussis sur le total). Le classement général range les duos par nombre de niveaux réussis, puis par total de leurs meilleurs temps. | Vue `duo_progress_v` | 62 à 64 |
| RG15 | La date de dernière connexion d'un joueur est mise à jour à chaque connexion et n'est jamais antérieure à son inscription. | `connect_player`, `ck_players_last_login` | 65, 66 |
| RG16 | Traçabilité : chaque ligne garde sa date de création, le joueur qui l'a créée, la date de sa dernière modification et le joueur qui l'a faite (vide quand c'est le système). La création ne change jamais. | Colonnes d'audit et trigger `set_audit_columns()` dans chaque table | 67 à 72 |

Les numéros de tests renvoient à `tests/tests.sql`, qui vérifie chaque règle automatiquement. Les tests 1 à 12 vérifient la structure et les règles du cours (section 10).

## 4. Dictionnaire des données

Le dictionnaire complet est dans [`dictionnaire_donnees.md`](dictionnaire_donnees.md), au format du cours : **Nom, Description, Nature, Justification, Type, Règle**, avec en plus la colonne ou la vue du MPD qui correspond à chaque donnée.

Ce qu'il faut en retenir :

- **20 données stockées** : 14 persistantes et 6 persistantes calculées (les 5 identifiants attribués par la base et l'empreinte du mot de passe).
- **12 données calculées**, jamais stockées : meilleur temps, nombre de réussites, rangs, niveaux débloqués, joueur du présent… Chacune a sa règle de calcul et elle est calculée par une vue.
- **1 donnée saisie**, jamais stockée : le mot de passe en clair.
- **Aucun paramètre** : les seules constantes (3 à 20 caractères pour un pseudo, 2 joueurs par duo) sont des règles fixes, garanties par la structure et les contraintes `CHECK`.

## 5. Dépendances fonctionnelles

**Couverture minimale** (notation du cours : X → Y, « X donne Y ») :

```
id_joueur   → pseudo                     id_niveau   → id_monde
id_joueur   → mdp_hash                   id_niveau   → numero_niveau
id_joueur   → date_inscription           id_niveau   → nom_niveau
id_joueur   → date_derniere_connexion    id_niveau   → code_scene

id_duo      → id_premier_joueur          id_reussite → id_duo
id_duo      → id_second_joueur           id_reussite → id_niveau
id_duo      → date_creation              id_reussite → id_joueur_passe
                                         id_reussite → temps_ms
id_monde    → nom_monde                  id_reussite → date_reussite
id_monde    → ordre_affichage
```

`id_premier_joueur`, `id_second_joueur` et `id_joueur_passe` sont des **rôles** de `id_joueur` : leurs valeurs sont des numéros de joueurs, comme `InseeMère` et `InseePère` dans l'exemple des associations réflexives du cours.

C'est bien une couverture minimale :

- **DF canoniques** : une seule donnée à droite de chaque flèche ;
- **DF élémentaires** : une seule donnée à gauche, donc aucun attribut superflu ;
- **DF directes** : aucune n'est obtenue par transitivité. Par exemple, `id_reussite → id_monde` n'est pas écrite, car elle se déduit de `id_reussite → id_niveau` et `id_niveau → id_monde`.

**Clés candidates.** D'autres données déterminent aussi une ligne : `pseudo` (pour un joueur), `code_scene` ou le couple (`id_monde`, `numero_niveau`) pour un niveau, `nom_monde` ou `ordre_affichage` pour un monde, le couple (`id_premier_joueur`, `id_second_joueur`) pour un duo. Elles ne sont pas choisies comme clés primaires (la règle du cours impose un entier auto-incrémenté), mais elles sont protégées par des contraintes d'unicité.

**Graphe des DF.** Chaque clé simple est à l'origine d'une entité ; une flèche entre deux clés donne une association 1,N (CIF) :

![Graphe des dépendances fonctionnelles](graphe_df.png)

Source : [`graphe_df.dot`](graphe_df.dot) (Graphviz).

## 6. Modèle conceptuel (MCD)

![MCD](mcd.png)

Source : [`mcd.mcd`](mcd.mcd) (Mocodo, à coller sur [mocodo.net](https://www.mocodo.net/)). Le MCD est écrit en français, la langue du métier ; le MPD suit la norme de nommage du cours R4.03 (section 8).

**Entités** (une par clé du graphe des DF) : JOUEUR, DUO, MONDE, NIVEAU, REUSSITE.

**Associations et cardinalités** (une par DF entre deux clés) :

- **PREMIER_JOUEUR** et **SECOND_JOUEUR** (JOUEUR – DUO). Un joueur est le premier joueur de zéro, un ou plusieurs duos (0,N), et de même pour le second. Un duo a exactement un premier joueur et un second joueur (1,1).
  On utilise deux associations plutôt qu'une seule association « COMPOSER » de cardinalité 2,2 : chaque joueur a une place précise dans le duo. Cela donne deux clés étrangères simples, sur lesquelles on peut poser les contraintes de RG3 et RG4.
- **APPARTENIR** (MONDE – NIVEAU). Un monde contient zéro ou plusieurs niveaux (0,N). Un niveau appartient à exactement un monde (1,1).
  Côté monde, on note 0,N et non 1,N : un monde est créé avant ses niveaux, et la base ne pourrait pas imposer « au moins un niveau » sans contrainte différée. Le MCD décrit ce que la base garantit réellement.
- **OBTENIR** (DUO – REUSSITE). Un duo obtient zéro ou plusieurs réussites (0,N). Une réussite est obtenue par exactement un duo (1,1).
- **CONCERNER** (NIVEAU – REUSSITE). Un niveau est concerné par zéro ou plusieurs réussites (0,N). Une réussite concerne exactement un niveau (1,1).
- **JOUER_LE_PASSE** (JOUEUR – REUSSITE). Un joueur a joué le passé dans zéro ou plusieurs réussites (0,N). Dans une réussite, exactement un joueur jouait le passé (1,1).

**Pourquoi REUSSITE est une entité, et pas une association entre DUO et NIVEAU.** Un duo peut réussir le même niveau plusieurs fois. Une association DUO – NIVEAU n'aurait qu'une occurrence par couple (duo, niveau), donc un seul temps. Chaque réussite est un fait distinct, avec son temps, sa date et son joueur du passé : c'est une entité, identifiée par `id_reussite`. C'est le même cas que les temps au tour d'une course dans le cours R4.03 : une ligne par mesure, pas une colonne par tour.

**L'époque jouée.** Dans chaque réussite, un joueur du duo joue le passé et l'autre le présent. On stocke seulement le joueur du passé (association JOUER_LE_PASSE) : le joueur du présent est forcément l'autre joueur du duo. C'est une donnée calculée, donc non stockée, ce qui évite toute contradiction.

## 7. Modèle logique (MLD)

Règles de passage du cours :

- **Règle A** : à chaque entité correspond une table.
- **Règle B** : à chaque identifiant correspond une clé primaire.
- **Règle C** : deux entités liées par une CIF (association 1,N) : l'identifiant de l'entité du côté 0,N est repris dans la table du côté 1,1, comme clé étrangère :
  - PREMIER_JOUEUR et SECOND_JOUEUR → `first_player_id` et `second_player_id` dans `duos` ;
  - APPARTENIR → `world_id` dans `levels` ;
  - OBTENIR → `duo_id` dans `completions` ;
  - JOUER_LE_PASSE → `past_player_id` dans `completions` ;
  - CONCERNER → `level_id` dans `completions`.
- **Règle D** : une association N,N deviendrait une table de relation ; le modèle n'en contient pas.

Notation du cours : clé primaire précédée de #, clé étrangère précédée de *. Les noms sont ceux du MPD (section 8).

- **players** (#player_id, nickname, password_hash, last_login_date)
- **duos** (#duo_id, *first_player_id, *second_player_id)
- **worlds** (#world_id, world_name, display_order)
- **levels** (#level_id, *world_id, level_number, level_name, scene_code)
- **completions** (#completion_id, *duo_id, *past_player_id, *level_id, time_ms)

![MLD](mld.png)

Clés primaires soulignées, clés étrangères précédées de *. Le MLD ne contient que les données du métier : les colonnes d'audit sont des colonnes techniques, ajoutées au moment du MPD (section 8), comme le prévoit le cours R4.03. Le détail de chaque colonne est dans [`dictionnaire_donnees.md`](dictionnaire_donnees.md).

## 8. Modèle physique (MPD) : règles du cours R4.03

Le MPD est le script [`schema.sql`](../schema.sql) pour PostgreSQL 16. Il applique les règles de normalisation et les principes de base du cours R4.03. Chaque règle vérifiable l'est par un test automatique.

Par rapport au MLD, le MPD ajoute les types PostgreSQL, les contraintes, les index et les quatre colonnes d'audit de chaque table (`creation_date`, `*created_by`, `last_modification_date`, `*last_modified_by`) :

- **players** (#player_id, nickname, password_hash, last_login_date, creation_date, *created_by, last_modification_date, *last_modified_by)
- **duos** (#duo_id, *first_player_id, *second_player_id, creation_date, *created_by, last_modification_date, *last_modified_by)
- **worlds** (#world_id, world_name, display_order, creation_date, *created_by, last_modification_date, *last_modified_by)
- **levels** (#level_id, *world_id, level_number, level_name, scene_code, creation_date, *created_by, last_modification_date, *last_modified_by)
- **completions** (#completion_id, *duo_id, *past_player_id, *level_id, time_ms, creation_date, *created_by, last_modification_date, *last_modified_by)

![MPD](mpd.png)

Colonnes d'audit en gris. Dans toutes les tables, `created_by` et `last_modified_by` sont des clés étrangères vers `players(player_id)` ; ces flèches ne sont pas dessinées, pour que le schéma reste lisible. Les types et les contraintes de chaque colonne sont dans [`dictionnaire_donnees.md`](dictionnaire_donnees.md).

### Règles de normalisation et principes de base (sections 1 et 2 du cours)

| Règle du cours | Application dans la base | Vérifiée par |
|---|---|---|
| 1FN, 2FN, 3FN | Voir section 9. | - |
| 2.1 Nommage | Tables en anglais, au pluriel (`players`, `duos`, `worlds`, `levels`, `completions`) ; colonnes au singulier (`nickname`, `time_ms`…). | test N1 |
| 2.2 Clé primaire | Entier auto-incrémenté (`BIGINT GENERATED ALWAYS AS IDENTITY`, sans limite de taille), en première colonne, de même type dans toute la base, nommé comme la table au singulier suivi de `_id` (`player_id`, `completion_id`…). | tests N2, N3 |
| 2.2 Clés étrangères | Même type et même nom que la clé primaire visée (`duo_id`, `level_id`, `world_id`), ce qui simplifie les jointures. Quand une table vise deux fois `players`, le nom est précédé du rôle : `first_player_id`, `second_player_id`, `past_player_id`. | tests N4, N5 |
| 2.3 Absence de données calculées | Meilleur temps, nombre de réussites, rangs, progression, niveaux débloqués et joueur du présent ne sont pas stockés : ils sont calculés par les vues (`MIN`, `COUNT`, `SUM`, `RANK`). | dictionnaire (nature « calculé ») |
| 2.4 Classement fonctionnel | Aucune colonne de type ou de catégorie n'est nécessaire pour l'instant. Si l'équipe classe les niveaux (tutoriel, normal…), ce sera une colonne `level_type` dont les codes sont fixés à l'avance. | - |
| 2.5 Redondance | Une ligne par réussite (comme les temps au tour du cours) au lieu d'une colonne par niveau. Aucune date en double : l'inscription d'un joueur, la création d'un duo et la date d'une réussite sont la `creation_date` de la ligne. Le nom du monde n'est pas recopié dans `levels`, les pseudos ne sont pas recopiés dans `duos` ni dans `completions`. | - |
| 2.6 Colonnes d'audit | `creation_date`, `created_by`, `last_modification_date`, `last_modified_by` dans chaque table, remplies par le trigger `set_audit_columns()` : alimentées à l'insertion, la dernière modification initialisée avec la création, la création jamais modifiée. `created_by` et `last_modified_by` sont des clés étrangères vers le joueur qui a fait l'action (vides quand c'est le système). | test N6, RG16 |
| 2.7 Colonnes OUI / NON | Aucune colonne oui / non dans les tables. Dans les vues, la seule (`completed_flag` de `unlocked_levels_v`) suit le format du cours : suffixe `_FLAG`, `VARCHAR(1)`, valeurs `Y` et `N`. | test N8 |
| Vues | Suffixées de `_v`, comme l'exemple `sports_v` du cours (`unlocked_levels_v`, `level_rankings_v`…). | test N7 |

### Autres règles (section 3 du cours)

| Règle du cours | Décision | Pourquoi |
|---|---|---|
| 3.1 Référentiels externes | Non utilisée. | Le jeu n'a besoin d'aucune donnée externe (adresses, départements…). |
| 3.2 Petits référentiels (`REF_VALUES`) | Non utilisée pour l'instant. | La base ne contient aucune liste de codes. L'époque jouée n'est pas un code `PASSE` / `PRESENT` : elle est donnée par la clé étrangère `past_player_id`, ce qui est plus sûr (le joueur doit exister et faire partie du duo). Si des codes apparaissent (type de niveau…), ils iront dans une table `ref_values`. |
| 3.3 Traduction (`_TL`) | Non utilisée pour l'instant. | Les noms des mondes et des niveaux ne sont affichés que dans une langue. Si une deuxième langue est ajoutée, on créera `worlds_tl` et `levels_tl` (clé : identifiant + langue) et des vues traduites. |
| 3.4 Tables d'historique (`_H`) | Pas de table `_H` à part. | `completions` est déjà l'historique des réussites : une ligne par réussite, jamais modifiée. L'historique des salles est un journal technique, sorti de la base (fichier de logs). |

## 9. Vérification des formes normales

Le schéma est en troisième forme normale (3FN). Les définitions sont celles du cours :

- **1FN** : tout attribut est atomique et chaque relation a une clé minimale et suffisante. Une seule valeur par colonne (pas de liste de joueurs ni de liste de temps) et une clé primaire dans chaque table. Cela correspond à des DF toutes **canoniques**.
- **2FN** : en 1FN, et tout attribut non clé dépend de toute la clé. Toutes les clés primaires sont simples (un seul attribut), donc aucun attribut ne peut dépendre d'une partie seulement de la clé. Cela correspond à des DF toutes **élémentaires**.
- **3FN** : en 2FN, et aucun attribut non clé ne dépend d'un autre attribut non clé. Le nom du monde n'est pas dans `levels`, les pseudos ne sont pas dans `duos` ni dans `completions`, et le joueur du présent n'est pas stocké puisqu'il se déduit du duo et du joueur du passé. Cela correspond à des DF toutes **directes**.

## 10. Cohérence du modèle

Douze vérifications automatiques (tests 1 à 12 de `tests/tests.sql`) contrôlent la structure de la base créée :

| Test | Vérification | Résultat attendu |
|---|---|---|
| S1 | Chaque table a une clé primaire. | Les 5 tables |
| S2 | Aucune table n'est isolée : chacune est reliée à une autre par une clé étrangère (hors colonnes d'audit). | Aucune exception |
| S3 | Chaque clé primaire est réutilisée par une clé étrangère d'une autre table. | Toutes, sauf celle de `completions` |
| S4 | Chaque clé étrangère est couverte par un index (hors colonnes d'audit). | Aucune exception |
| N1 | Chaque nom de table est au pluriel. | Les 5 tables |
| N2 | Clé primaire sur une colonne, en première position, nommée `<table au singulier>_id`. | Les 5 tables |
| N3 | Chaque clé primaire est un `BIGINT` auto-incrémenté. | Les 5 tables |
| N4 | Chaque clé étrangère a le même type que la clé visée. | Toutes |
| N5 | Chaque clé étrangère porte le nom de la clé visée, éventuellement précédé d'un rôle. | Toutes (hors audit) |
| N6 | Chaque table a les 4 colonnes d'audit et le trigger qui les remplit. | Les 5 tables |
| N7 | Chaque vue est suffixée de `_v`. | Les 6 vues |
| N8 | Chaque colonne `_flag` est un `VARCHAR(1)`. | `completed_flag` |

La clé de `completions` n'est reprise nulle part : c'est le bout de la chaîne, rien ne dépend d'une réussite. Elle reste indispensable, car c'est elle qui identifie chaque réussite de façon unique (intégrité d'entité). Une clé primaire n'a pas besoin d'être réutilisée ailleurs pour être utile ; ce qui serait incohérent, c'est une table reliée à rien.

Les colonnes d'audit `created_by` et `last_modified_by` ne sont pas indexées : elles servent à la traçabilité, pas aux jointures ni aux recherches.

**Correspondance des noms du MCD au script SQL :**

| MCD | MLD / MPD | Contrainte SQL |
|---|---|---|
| Entité JOUEUR, identifiant id_joueur | `players` (#player_id, …) | `pk_players` |
| Entité DUO, identifiant id_duo | `duos` (#duo_id, …) | `pk_duos` |
| Entité MONDE, identifiant id_monde | `worlds` (#world_id, …) | `pk_worlds` |
| Entité NIVEAU, identifiant id_niveau | `levels` (#level_id, …) | `pk_levels` |
| Entité REUSSITE, identifiant id_reussite | `completions` (#completion_id, …) | `pk_completions` |
| PREMIER_JOUEUR, SECOND_JOUEUR | *first_player_id, *second_player_id dans `duos` | `fk_duos_first_player`, `fk_duos_second_player` |
| APPARTENIR | *world_id dans `levels` | `fk_levels_world` |
| OBTENIR | *duo_id dans `completions` | `fk_completions_duo` |
| JOUER_LE_PASSE | *past_player_id dans `completions` | `fk_completions_past_player` |
| CONCERNER | *level_id dans `completions` | `fk_completions_level` |

## 11. Choix techniques

**PostgreSQL 16.** SGBD relationnel libre, déjà installé sur la VM services par les scripts de déploiement de l'équipe. Il permet de vérifier les règles dans la base elle-même (contraintes, triggers) et propose les fonctions de fenêtrage utilisées par les vues (`LAG`, `RANK`). La même version tourne en local pour les tests.

**Garder toutes les réussites.** Plutôt que de ne garder que le meilleur temps, on garde chaque réussite : aucune information n'est perdue, et on peut en tirer le meilleur temps, le nombre de réussites, l'historique ou l'évolution des temps d'un duo.

**Clés techniques.** Chaque table a un identifiant `BIGINT` attribué par la base (`GENERATED ALWAYS AS IDENTITY`, la syntaxe de la norme SQL), comme le demande le cours. Le pseudo n'est pas utilisé comme clé : un entier est plus léger dans les jointures, et le pseudo pourra changer sans toucher aux autres tables.

**Temps en millisecondes.** Un entier en millisecondes garde la précision du chronomètre du jeu et évite les ex aequo artificiels au classement. Un `INTEGER` va jusqu'à environ 24 jours, largement suffisant pour un niveau.

**Règles vérifiées par la base.** Clés étrangères, `UNIQUE`, `CHECK` et les triggers garantissent qu'aucune donnée incohérente ne peut être enregistrée, même en cas de bug dans l'API ou dans le jeu.

**Audit automatique.** Un seul trigger, `set_audit_columns()`, remplit les colonnes d'audit des cinq tables. L'API indique le joueur qui fait l'action avec `set_config('app.player_id', …)` au début de la transaction ; sans cette information, la base considère que c'est le système.

**Fonctions appelées par l'API.** L'API appelle des fonctions pour les comptes (`register_player`, `get_player_credentials`, `connect_player`) et pour le jeu (`get_duo`, `record_completion`), et lit des vues. Elle n'a pas de SQL complexe à écrire, et les valeurs sont toujours passées en paramètres (`$1`, `$2`…), ce qui protège contre l'injection SQL.

**Script ré-exécutable.** `deploy.sh` relance `schema.sql` à chaque déploiement. Le script ne crée que ce qui manque (`IF NOT EXISTS`), remplace les vues et les fonctions (`CREATE OR REPLACE`) et n'efface aucune donnée. Il s'exécute dans une transaction : en cas d'erreur, rien n'est appliqué. Un changement de structure qui efface des données passe par un script dans `migrations/`. Un changement qui n'efface rien est appliqué par `schema.sql` lui-même : c'est le cas du mot de passe devenu obligatoire, ajouté sans bloquer le déploiement si d'anciens joueurs n'en ont pas.

**Index.** En plus des index créés par les clés primaires et les contraintes `UNIQUE` : `ix_duos_second_player`, `ix_completions_duo_level` (réussites d'un duo sur un niveau, triées par temps : déblocage et meilleur temps), `ix_completions_level` (classement d'un niveau) et `ix_completions_past_player`.

**Données sensibles.** Les mots de passe ne sont jamais stockés en clair : l'API les hache avec bcrypt, et la base refuse toute valeur qui n'est pas une empreinte bcrypt (`ck_players_password_hash`). Le mot de passe de la base est dans un fichier `.env`, exclu du dépôt Git.

## 12. Limites connues et évolutions possibles

- Relancer `schema.sql` ne modifie pas une table qui existe déjà. Toute évolution de structure (nouvelle colonne, nouvelle contrainte, vue dont les colonnes changent) doit être écrite dans un nouveau fichier de `migrations/`.
- Le déblocage est linéaire. Si l'équipe veut plusieurs chemins possibles, il faudra une table de dépendances entre niveaux à la place de l'ordre (monde, numéro).
- L'API se connecte avec le propriétaire de la base. On pourra créer un rôle PostgreSQL dédié, qui n'aurait le droit que de lire les vues et d'exécuter les trois fonctions.
- La table `completions` grandit à chaque niveau réussi. Avec l'index `ix_completions_duo_level`, les calculs restent rapides pour le volume d'un jeu d'étudiants ; à très grande échelle, on rendrait le meilleur temps « persistant calculé » (table ou vue matérialisée), comme le prévoit le cours pour les problèmes de performance.
- La base n'impose pas qu'un monde contienne au moins un niveau (voir le MCD).
- Les colonnes `created_by` et `last_modified_by` ne sont remplies que si l'API indique le joueur de la requête.
