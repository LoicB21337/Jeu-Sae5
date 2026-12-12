extends Node

# Adresse de l'orchestrateur (lobby) qui crée les salles et donne leur adresse.
const LOBBY_URL := "http://10.97.0.28:3000" # A utiliser pour le local
#const LOBBY_URL := "http://10.1.136.64:3000"

# Préchargé pour ne pas dépendre du cache des classes globales du projet.
const GameSettingsScript := preload("res://Scripts/game_settings.gd")

# Session locale enregistrée sur le disque : permet de rester connecté après
# un redémarrage du jeu.
const SESSION_PATH := "user://session.cfg"

# Code de la salle reçu du lobby.
var room_code: String

# Pseudo du joueur connecté localement (rempli par l'écran de connexion).
var player_name: String = ""

# Identifiant du joueur en base (0 = pas connecté), rempli par l'écran de connexion.
var player_id: int = 0

# Dernier message d'erreur à afficher une seule fois dans le menu principal
# (par exemple quand le serveur refuse une session en double).
var last_error: String = ""


# Vrai quand un compte a été validé par le serveur : les boutons Jouer et
# Rejoindre restent désactivés tant que ce n'est pas le cas.
func is_logged_in() -> bool:
	return player_id > 0


# Enregistre le compte connecté sur le disque.
func save_session() -> void:
	var config := ConfigFile.new()
	config.set_value("player", "id", player_id)
	config.set_value("player", "name", player_name)
	var error := config.save(SESSION_PATH)
	if error != OK:
		push_warning("Impossible d'enregistrer la session : %s." % error_string(error))


# Déconnecte le joueur et efface la session enregistrée.
func clear_session() -> void:
	player_id = 0
	player_name = ""
	save_session()


# Recharge le compte connecté au démarrage, s'il y en a un de valide.
func _load_session() -> void:
	var config := ConfigFile.new()
	if config.load(SESSION_PATH) != OK:
		return

	var saved_id := int(config.get_value("player", "id", 0))
	var saved_name := str(config.get_value("player", "name", ""))
	if saved_id > 0 and not saved_name.is_empty():
		player_id = saved_id
		player_name = saved_name


func _on_connected_to_server() -> void:
	if is_logged_in():
		register_identity.rpc_id(1, player_id, player_name)


func _ready() -> void:
	_load_session()

	# Chaque client annonce son compte au serveur de jeu dès qu'il est connecté.
	# C'est ce qui permet de retrouver le duo en base (les deux joueurs).
	multiplayer.connected_to_server.connect(_on_connected_to_server)

	var window := get_window()

	# Nécessaire pour que content_scale_size (menu Résolution) et
	# content_scale_factor (échelle de l'interface) soient pris en compte.
	# Sans ce mode, changer la résolution interne n'a aucun effet visible.
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT

	# Applique les réglages sauvegardés (ou la résolution de l'écran détecté
	# à la première ouverture).
	var settings := GameSettingsScript.load_from_disk()
	if settings.resolution.x > 0 and settings.resolution.y > 0:
		window.content_scale_size = settings.resolution
	window.content_scale_factor = settings.ui_scale

	if settings.fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
# Scènes du parcours de jeu.
const WAITING_SCENE := "res://Scenes/waiting_menu.tscn"
const SELECTION_SCENE := "res://Scenes/level_select.tscn"
const GAME_SCENE := "res://Scenes/level.tscn"
const MENU_SCENE := "res://Scenes/main_menu.tscn"

# Place du joueur local dans la salle : 1 = créateur, 2 = joueur qui rejoint.
# 0 tant qu'aucune salle n'a été créée ou rejointe.
var player_slot: int = 0


# Godot utilise un OfflineMultiplayerPeer par défaut : has_multiplayer_peer()
# renvoie donc vrai même hors réseau. Ce helper ne détecte que les vrais pairs.
func has_network_peer() -> bool:
	return multiplayer.has_multiplayer_peer() \
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)


# Vrai si le joueur local est le joueur 1 (le maître) qui pilote les menus.
# Hors réseau on autorise tout, pour pouvoir tester les scènes seules.
func is_local_master() -> bool:
	if not has_network_peer():
		return true
	return master_id != 0 and master_id == multiplayer.get_unique_id()


# ---------------------------------------------------------------------------
# Synchronisation de l'écran d'attente.
# Le serveur (autorité) tient cet état et le diffuse aux clients.
# ---------------------------------------------------------------------------

# Émis chez chaque client quand le serveur envoie l'état de la salle.
signal lobby_state_changed(player1_connected: bool, player2_connected: bool, local_is_master: bool, swapped: bool)

# Identifiants réseau des deux places. 0 = place vide.
var player1_id: int = 0
var player2_id: int = 0

# Joueur qui contrôle les boutons du menu d'attente.
var master_id: int = 0

# Vrai quand les cartes Joueur 1 / Joueur 2 ont été échangées visuellement.
var layout_swapped: bool = false

# Liste des joueurs connectés, dans l'ordre d'arrivée (serveur uniquement).
var _players: Array[int] = []

# Comptes en base associés aux pairs réseau : { peer_id: player_id }.
# Le serveur le tient à jour, puis le diffuse avec l'état de la salle.
var _db_ids: Dictionary = {}

# Émis chez le client quand le serveur refuse sa session (compte déjà utilisé
# par l'autre joueur de la salle).
signal session_rejected(reason: String)
signal start_refused(reason: String)


# --- Côté serveur ---------------------------------------------------------

func add_player(peer_id: int) -> void:
	if not _players.has(peer_id):
		_players.append(peer_id)

	if player1_id == 0:
		player1_id = peer_id
	elif player2_id == 0 and peer_id != player1_id:
		player2_id = peer_id

	# Le joueur 1 est toujours le maître.
	master_id = player1_id

	_broadcast_lobby_state()


func remove_player(peer_id: int) -> void:
	_players.erase(peer_id)
	_db_ids.erase(peer_id)

	if player1_id == peer_id:
		# Le joueur 2 est promu joueur 1 : il récupère le contrôle.
		player1_id = player2_id
		player2_id = 0
	elif player2_id == peer_id:
		player2_id = 0

	master_id = player1_id

	# Après un départ, on revient à l'ordre standard des cartes.
	layout_swapped = false

	# Plus personne : on remet la salle dans son état initial.
	if player1_id == 0 and player2_id == 0:
		master_id = 0

	# Le duo est rompu : les niveaux restant à envoyer ne peuvent plus être
	# attribués avec certitude. On repart proprement pour le prochain duo.
	_report_queue.clear()
	_report_duo_key = ""
	_report_attempts = 0

	_broadcast_lobby_state()


func swap_for(peer_id: int) -> void:
	# Seul le maître peut demander l'échange, et il faut deux joueurs.
	if peer_id != master_id:
		return
	if player1_id == 0 or player2_id == 0:
		return

	var old_player1 := player1_id
	player1_id = player2_id
	player2_id = old_player1
	master_id = player1_id
	layout_swapped = not layout_swapped
	_broadcast_lobby_state()


func _broadcast_lobby_state() -> void:
	if multiplayer == null:
		return
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	apply_lobby_state.rpc(player1_id, player2_id, master_id, layout_swapped, _db_ids)


# --- RPC ----------------------------------------------------------------

# Client -> serveur : annonce le compte en base du joueur connecté.
@rpc("any_peer", "call_remote", "reliable")
func register_identity(account_id: int, _nickname: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0 or account_id <= 0:
		return

	# Un compte ne peut occuper qu'une seule place : sinon deux sessions du
	# même joueur pourraient jouer ensemble. Le pair qui arrive en second est
	# refusé et déconnecté ; le premier garde sa place dans la salle.
	for peer in _db_ids:
		if int(peer) != sender and int(_db_ids[peer]) == account_id:
			_reject_duplicate_account(sender, account_id)
			return

	_db_ids[sender] = account_id
	_broadcast_lobby_state()
	# Les deux comptes sont peut-être maintenant connus : envoie les niveaux
	# atteints qui attendaient dans la file.
	call_deferred("_flush_report_queue")


# Refuse une session qui réutilise le compte déjà présent dans la salle.
func _reject_duplicate_account(peer_id: int, account_id: int) -> void:
	push_warning("Compte %d déjà connecté : session du pair %d refusée." % [account_id, peer_id])

	# Retire immédiatement la place pour que la partie ne puisse pas démarrer
	# entre le moment du refus et la déconnexion effective du pair.
	remove_player(peer_id)

	notify_session_rejected.rpc_id(peer_id, "Ce compte est déjà connecté dans cette salle.")
	_disconnect_peer_later(peer_id)


# Laisse le temps au RPC de refus d'arriver avant de couper la connexion.
func _disconnect_peer_later(peer_id: int) -> void:
	await get_tree().create_timer(0.25).timeout
	if not has_network_peer() or not multiplayer.is_server():
		return
	if multiplayer.get_peers().has(peer_id):
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)


# Serveur -> client refusé : affiche la raison puis quitte la salle.
@rpc("authority", "call_remote", "reliable")
func notify_session_rejected(reason: String) -> void:
	last_error = reason
	session_rejected.emit(reason)


# Vrai si les deux places ont annoncé leur compte et que ces comptes diffèrent.
func accounts_verified_distinct() -> bool:
	var first := account_id_for_peer(player1_id)
	var second := account_id_for_peer(player2_id)
	return first > 0 and second > 0 and first != second


# Vrai si les deux places utilisent le même compte (ne devrait jamais arriver
# côté serveur, mais sert aussi à l'affichage défensif du menu d'attente).
func has_duplicate_accounts() -> bool:
	var first := account_id_for_peer(player1_id)
	var second := account_id_for_peer(player2_id)
	return first > 0 and second > 0 and first == second


# Client -> serveur : demande l'état courant (à l'ouverture du menu d'attente).
@rpc("any_peer", "call_remote", "reliable")
func request_lobby_state() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	apply_lobby_state.rpc_id(sender, player1_id, player2_id, master_id, layout_swapped, _db_ids)


# Client -> serveur : demande à échanger les rôles.
@rpc("any_peer", "call_remote", "reliable")
func request_swap() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	swap_for(sender)


# Serveur -> clients : nouvel état de la salle.
@rpc("authority", "call_remote", "reliable")
func apply_lobby_state(p1_id: int, p2_id: int, new_master_id: int, swapped: bool, db_ids: Dictionary) -> void:
	player1_id = p1_id
	player2_id = p2_id
	master_id = new_master_id
	layout_swapped = swapped

	_db_ids.clear()
	for peer in db_ids:
		var account_id := int(db_ids[peer])
		if account_id > 0:
			_db_ids[int(peer)] = account_id

	var local_id := multiplayer.get_unique_id()
	if local_id == p1_id:
		player_slot = 1
	elif local_id == p2_id:
		player_slot = 2
	else:
		player_slot = 0

	lobby_state_changed.emit(p1_id != 0, p2_id != 0, local_id == new_master_id, swapped)

	# Les comptes du duo peuvent être arrivés ou avoir changé : recharge la
	# progression depuis la base, quel que soit l'écran affiché.
	call_deferred("refresh_progress")


# Identifiant du compte en base d'un pair réseau (0 si inconnu).
func account_id_for_peer(peer_id: int) -> int:
	if not _db_ids.has(peer_id):
		return 0
	return int(_db_ids[peer_id])


# Identifiants des deux comptes du duo, triés, ou [] si les deux joueurs
# ne sont pas encore connus. L'ordre n'a pas d'importance pour la base.
func duo_account_ids() -> Array[int]:
	var ids: Array[int] = []
	for peer in [player1_id, player2_id]:
		var account_id := account_id_for_peer(peer)
		if account_id > 0 and not ids.has(account_id):
			ids.append(account_id)
	ids.sort()
	if ids.size() != 2:
		return []
	return ids


# Compte du joueur qui joue le passé (Joueur 2), à défaut le premier du duo.
func past_account_id() -> int:
	var past_id := account_id_for_peer(player2_id)
	if past_id > 0:
		return past_id
	var ids := duo_account_ids()
	return ids[0] if ids.size() == 2 else 0


# Réinitialise l'état local (appelé en quittant la salle).
func reset_lobby() -> void:
	_players.clear()
	_db_ids.clear()
	player1_id = 0
	player2_id = 0
	master_id = 0
	layout_swapped = false
	player_slot = 0
	room_code = ""
	reset_progress()
# ---------------------------------------------------------------------------
# Session est un "autoload" : créé au lancement du jeu, il n'est jamais détruit
# quand on change de scène. C'est le carnet commun au menu, à la sélection,
# au niveau et (plus tard) au serveur.
# ---------------------------------------------------------------------------


# Monde choisi dans la barre du haut (0 = Monde 1, 1 = Monde 2, ...).
# Écrit par le bouton Lancer, lu par level.gd au démarrage.
var selected_world: int = 0

# Niveau choisi dans la grille (index global dans la liste des niveaux).
# Écrit par le bouton Lancer, lu par level.gd au démarrage.
var selected_level: int = 0

# Scène Godot du niveau choisi : c'est elle qui est réellement chargée.
var selected_scene_code: String = ""


# ---------------------------------------------------------------------------
# Progression : le niveau le plus avancé atteint par le duo.
# La base fait autorité ; la même valeur est gardée en mémoire pour l'affichage.
# ---------------------------------------------------------------------------

signal progress_updated

# Ordre des scènes, identique à l'ordre monde/niveau de la base. Pour ajouter
# un niveau, il suffit d'ajouter sa scène ici et son chemin dans LEVEL_SCENES.
const SCENE_ORDER := [
	"world_one",
	"world_two",
	"world_three",
	"world_four",
	"world_five",
	"world_six",
	"world_seven",
	"world_eight",
	"world_nine",
]

# Scènes explicitement branchées (override). Par défaut, on résout par
# convention de nommage : res://Scenes/<scene_code>_present.tscn / _past.tscn.
# Un niveau devient jouable automatiquement quand ses deux scènes existent.
const LEVEL_SCENES := {}

# Liste utilisée tant que la réponse de l'API n'est pas arrivée (ou hors ligne).
# Inclut le monde 3 (pas encore fini) pour que l'UI l'affiche.
const DEFAULT_LEVELS := [
	{"ordinal": 1, "world_display_order": 1, "world_name": "Monde 1", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_one"},
	{"ordinal": 2, "world_display_order": 1, "world_name": "Monde 1", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_two"},
	{"ordinal": 3, "world_display_order": 1, "world_name": "Monde 1", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_three"},
	{"ordinal": 4, "world_display_order": 2, "world_name": "Monde 2", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_four"},
	{"ordinal": 5, "world_display_order": 2, "world_name": "Monde 2", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_five"},
	{"ordinal": 6, "world_display_order": 2, "world_name": "Monde 2", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_six"},
	{"ordinal": 7, "world_display_order": 3, "world_name": "Monde 3", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_seven"},
	{"ordinal": 8, "world_display_order": 3, "world_name": "Monde 3", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_eight"},
	{"ordinal": 9, "world_display_order": 3, "world_name": "Monde 3", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_nine"},
]

# Niveau maximum atteint, en numéro global 1-based (0 = aucun niveau chargé).
var max_reached_level: int = 0

# Niveaux connus, dans l'ordre de la base (remplacés par la réponse de l'API).
var levels: Array = DEFAULT_LEVELS.duplicate(true)

# Nombre de tentatives avant d'abandonner un envoi / une lecture.
const API_MAX_ATTEMPTS := 4
const API_RETRY_DELAY := 1.5

# File d'attente des niveaux à envoyer à l'API (le serveur seulement).
var _report_queue: Array[Dictionary] = []
var _report_busy := false
var _report_attempts := 0

# Duo auquel appartiennent les niveaux en attente. Si un autre duo se forme
# avant l'envoi, la file est jetée au lieu d'attribuer les niveaux au mauvais duo.
var _report_duo_key := ""

# Une seule lecture de progression à la fois.
var _progress_busy := false
var _progress_pending := false
var _progress_attempts := 0

# Duo (comptes triés) dont la progression est actuellement chargée. Sert à
# repartir de zéro quand un joueur est remplacé par un autre.
var _progress_duo_key := ""


# Efface la progression connue : appelé en quittant une salle, pour que le
# prochain duo reparte de ses propres données.
func reset_progress() -> void:
	max_reached_level = 0
	levels = DEFAULT_LEVELS.duplicate(true)
	selected_scene_code = ""
	selected_level = 0
	selected_world = 0
	_report_queue.clear()
	_report_busy = false
	_report_attempts = 0
	_report_duo_key = ""
	_progress_busy = false
	_progress_pending = false
	_progress_attempts = 0
	_progress_duo_key = ""


# Numéro global à partir duquel un niveau est disponible (fallback local).
# La source de vérité est la colonne `available` renvoyée par l'API (vue
# unlocked_levels_v). Ce calcul ne sert qu'avant la première réponse API.
func available_ordinal() -> int:
	return maxi(1, max_reached_level + 1)


func level_info(world: int, level: int) -> Dictionary:
	for info in levels:
		if int(info.get("world_display_order", 0)) == world + 1 \
			and int(info.get("level_number", 0)) == level + 1:
			return info
	return {}


func level_info_for_scene(scene_code: String) -> Dictionary:
	for info in levels:
		if str(info.get("scene_code", "")) == scene_code:
			return info
	return {}


func world_levels(world: int) -> Array:
	var result: Array = []
	for info in levels:
		if int(info.get("world_display_order", 0)) == world + 1:
			result.append(info)
	return result


func has_world(world: int) -> bool:
	return not world_levels(world).is_empty()


# Nom affiché d'un monde, tel qu'il est écrit en base.
func world_name(world: int) -> String:
	var list := world_levels(world)
	if list.is_empty():
		return "Monde %d" % (world + 1)
	return str(list[0].get("world_name", "Monde %d" % (world + 1)))


# Chemins des deux scènes (présent/past) pour un code de niveau.
# Convention : world_xxx_present/past.tscn ; override possible via LEVEL_SCENES.
func scene_paths(scene_code: String) -> Array:
	if scene_code.is_empty():
		return []
	if LEVEL_SCENES.has(scene_code):
		return LEVEL_SCENES.get(scene_code, [])
	return [
		"res://Scenes/%s_present.tscn" % scene_code,
		"res://Scenes/%s_past.tscn" % scene_code,
	]


# Vrai si la scène du niveau existe réellement dans le projet.
func has_scene(scene_code: String) -> bool:
	var paths := scene_paths(scene_code)
	if paths.size() < 2:
		return false
	return ResourceLoader.exists(str(paths[0])) and ResourceLoader.exists(str(paths[1]))


func scene_code_at(index: int) -> String:
	if index < 0 or index >= SCENE_ORDER.size():
		return ""
	return SCENE_ORDER[index]


func scene_index(scene_code: String) -> int:
	var idx := SCENE_ORDER.find(scene_code)
	if idx >= 0:
		return idx
	# Fallback : position dans la liste de niveaux chargée (API/DB).
	for i in range(levels.size()):
		if str(levels[i].get("scene_code", "")) == scene_code:
			return int(levels[i].get("ordinal", i + 1)) - 1
	return -1


# Un niveau est jouable si la base le connaît et si sa scène est branchée.
func is_level_playable(world: int, level: int) -> bool:
	var info := level_info(world, level)
	if info.is_empty():
		return false
	return has_scene(str(info.get("scene_code", "")))


# Un niveau est débloqué si la base le marque accessible (vue unlocked_levels_v,
# exposée par /progress). Fallback local si l'API n'a pas encore répondu.
func is_level_unlocked(world: int, level: int) -> bool:
	var info := level_info(world, level)
	if info.is_empty():
		return false
	if not has_scene(str(info.get("scene_code", ""))):
		return false
	if info.has("available") and info.get("available") != null:
		return bool(info.get("available"))
	return int(info.get("ordinal", 0)) <= available_ordinal()


# Un monde est ouvert dès qu'au moins un de ses niveaux est accessible
# (d'après la vue unlocked_levels_v exposée par /progress).
func is_world_unlocked(world: int) -> bool:
	if not has_world(world):
		return false
	for info in world_levels(world):
		if info.has("available"):
			if bool(info.get("available", false)):
				return true
		elif int(info.get("ordinal", 0)) <= available_ordinal():
			return true
	return false


# Met à jour la progression locale (affichage immédiat sur les deux clients).
func note_scene_reached(scene_code: String) -> void:
	var info := level_info_for_scene(scene_code)
	if info.is_empty():
		return
	var ordinal := int(info.get("ordinal", 0))
	if ordinal > max_reached_level:
		max_reached_level = ordinal
		progress_updated.emit()


# Garde le monde 3 visible même s'il n'est pas encore en DB / pas fini.
# Les niveaux réels prendront le relais automatiquement quand ils existeront
# en base (et leurs scènes seront détectées par convention de nommage).
func _ensure_placeholder_worlds() -> void:
	if has_world(2):
		return
	for n in range(1, 4):
		var code := "world_seven"
		if n == 2:
			code = "world_eight"
		elif n == 3:
			code = "world_nine"
		levels.append({
			"ordinal": 6 + n,
			"world_display_order": 3,
			"world_name": "Monde 3",
			"level_number": n,
			"level_name": "Niveau %d" % n,
			"scene_code": code,
			"available": false,
			"reached": false,
		})


# Mémorise une scène de niveau comme choix courant.
# Renvoie faux si la scène n'existe pas dans le projet.
func select_scene(scene_code: String) -> bool:
	if not has_scene(scene_code):
		return false
	selected_scene_code = scene_code
	var idx := scene_index(scene_code)
	selected_level = idx if idx >= 0 else 0
	var info := level_info_for_scene(scene_code)
	if not info.is_empty():
		selected_world = maxi(0, int(info.get("world_display_order", 1)) - 1)
	return true


# Sélectionne un niveau par défaut si rien de valide n'est encore choisi.
# Par défaut on reprend au niveau le plus avancé atteint par le duo.
func ensure_selected_scene() -> void:
	if not selected_scene_code.is_empty() and has_scene(selected_scene_code):
		return
	select_scene(latest_available_scene())


# Dernière scène jouable parmi les niveaux accessibles : c'est là que le duo
# reprend quand on relance une partie. S'appuie sur `available` (vue
# unlocked_levels_v côté API) quand présent.
func latest_available_scene() -> String:
	var result := ""
	var first_playable := ""
	for info in levels:
		var scene_code := str(info.get("scene_code", ""))
		if not has_scene(scene_code):
			continue
		if first_playable.is_empty():
			first_playable = scene_code
		var unlocked := false
		if info.has("available"):
			unlocked = bool(info.get("available", false))
		else:
			unlocked = int(info.get("ordinal", 0)) <= available_ordinal()
		if unlocked:
			result = scene_code
	if not result.is_empty():
		return result
	return first_playable


# --- API de progression ---------------------------------------------------

# Demande la progression du duo courant à l'API (via l'orchestrateur).
func refresh_progress() -> void:
	if _progress_busy:
		_progress_pending = true
		return
	var ids := duo_account_ids()
	if not has_network_peer() or ids.size() != 2:
		_ensure_placeholder_worlds()
		return

	# Nouveau duo (un joueur a été remplacé) : on oublie l'ancienne
	# progression avant de demander celle du nouveau duo.
	var key := "%d-%d" % [ids[0], ids[1]]
	if key != _progress_duo_key:
		# Un autre duo remplace le précédent : sa progression et les niveaux
		# restant à envoyer pour l'ancien duo ne sont plus valables.
		if not _progress_duo_key.is_empty():
			_report_queue.clear()
			_report_duo_key = ""
		_progress_duo_key = key
		_progress_attempts = 0
		max_reached_level = 0
		levels = DEFAULT_LEVELS.duplicate(true)
		_ensure_placeholder_worlds()
		selected_scene_code = ""
		progress_updated.emit()

	_progress_busy = true
	var url := "%s/progress?player1_id=%d&player2_id=%d" % [LOBBY_URL, ids[0], ids[1]]
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(_on_progress_fetched.bind(http, key))
	var err := http.request(url, [], HTTPClient.METHOD_GET)
	if err != OK:
		_progress_busy = false
		http.queue_free()


func _on_progress_fetched(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest, key: String) -> void:
	http.queue_free()

	# Ignore une réponse devenue obsolète : le duo a changé entre-temps.
	var ids := duo_account_ids()
	var current_key := "%d-%d" % [ids[0], ids[1]] if ids.size() == 2 else ""
	if key != current_key:
		_progress_busy = false
		_progress_attempts = 0
		_resume_pending_progress()
		return

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		if _is_transient_failure(result, response_code) and _progress_attempts < API_MAX_ATTEMPTS:
			_progress_attempts += 1
			_retry_progress_later()  # garde _progress_busy = true pendant l'attente
			return
		_progress_attempts = 0
		_progress_busy = false
		_ensure_placeholder_worlds()
		push_warning("Progression indisponible (HTTP %d, résultat %d)." % [response_code, result])
		_resume_pending_progress()
		return

	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		_progress_attempts = 0
		_progress_busy = false
		_ensure_placeholder_worlds()
		_resume_pending_progress()
		return

	_progress_attempts = 0
	_progress_busy = false
	max_reached_level = maxi(max_reached_level, int(data.get("max_reached_level", 0)))
	var fetched = data.get("levels", [])
	if typeof(fetched) == TYPE_ARRAY and not fetched.is_empty():
		levels = fetched
	_ensure_placeholder_worlds()
	progress_updated.emit()
	_resume_pending_progress()


func _retry_progress_later() -> void:
	await get_tree().create_timer(API_RETRY_DELAY).timeout
	_progress_busy = false
	refresh_progress()


func _resume_pending_progress() -> void:
	if _progress_pending:
		_progress_pending = false
		refresh_progress()


# Enregistre une réussite de niveau avec son temps réel (ms). En réseau, seul
# le serveur écrit en base : il connaît toujours les deux comptes du duo.
# Le déblocage est dérivé des complétions réelles (plus de temps factice).
func report_level_completed(scene_code: String, time_ms: int) -> void:
	if scene_code.is_empty() or time_ms <= 0:
		return

	# Affichage optimiste local (le niveau est réussi).
	note_scene_reached(scene_code)

	if not has_network_peer() or not multiplayer.is_server():
		return

	# Au démarrage du serveur, aucun joueur n'est encore là : inutile d'écrire.
	if multiplayer.get_peers().is_empty():
		return

	var key := _duo_key()
	if not key.is_empty() and key != _report_duo_key:
		_report_queue.clear()
		_report_attempts = 0
		_report_duo_key = key
	_report_queue.append({"scene_code": scene_code, "time_ms": time_ms})
	_flush_report_queue()


# Compat : ancien point d'entrée (chargement de niveau). On ne poste plus de
# temps factice ; la progression se met à jour à la vraie complétion.
func report_level_reached(_scene_code: String) -> void:
	# Intentionnellement vide côté écriture : le déblocage vient des complétions.
	pass


# Clé stable identifiant le duo courant ("" si les comptes ne sont pas connus).
func _duo_key() -> String:
	var ids := duo_account_ids()
	if ids.size() != 2:
		return ""
	return "%d-%d" % [ids[0], ids[1]]


func _flush_report_queue() -> void:
	if _report_busy or _report_queue.is_empty():
		return

	var ids := duo_account_ids()
	if ids.size() != 2:
		return

	var key := _duo_key()
	if not _report_duo_key.is_empty() and _report_duo_key != key:
		_report_queue.clear()
		_report_attempts = 0
		return
	_report_duo_key = key

	_report_busy = true
	var item: Dictionary = _report_queue.pop_front()
	var scene_code: String = str(item.get("scene_code", ""))
	var time_ms: int = int(item.get("time_ms", 0))
	var payload := {
		"player1_id": ids[0],
		"player2_id": ids[1],
		"scene_code": scene_code,
		"past_player_id": past_account_id(),
		"time_ms": time_ms,
	}
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(_on_completion_reported.bind(http, item))
	var err := http.request(
		LOBBY_URL + "/completions",
		["Content-Type: application/json"],
		HTTPClient.METHOD_POST,
		JSON.stringify(payload)
	)
	if err != OK:
		http.queue_free()
		_retry_or_drop_report(item, 0)


# Une erreur réseau ou serveur (5xx) peut être passagère : on retente quelques
# fois. Une erreur définitive (4xx) abandonne le niveau pour ne pas boucler.
func _is_transient_failure(result: int, response_code: int) -> bool:
	if result != HTTPRequest.RESULT_SUCCESS:
		return true
	return response_code == 408 or response_code == 429 or response_code >= 500


func _retry_or_drop_report(item: Dictionary, response_code: int) -> void:
	if _report_attempts < API_MAX_ATTEMPTS:
		_report_attempts += 1
		_report_queue.push_front(item)
		_retry_flush_later()  # garde _report_busy = true pendant l'attente
		return
	_report_attempts = 0
	_report_busy = false
	push_warning("Impossible d'enregistrer la complétion (HTTP %d)." % response_code)
	call_deferred("_flush_report_queue")


func _retry_flush_later() -> void:
	await get_tree().create_timer(API_RETRY_DELAY).timeout
	_report_busy = false
	_flush_report_queue()


func _on_completion_reported(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest, item: Dictionary) -> void:
	http.queue_free()

	if result == HTTPRequest.RESULT_SUCCESS and response_code == 201:
		_report_attempts = 0
		var data = JSON.parse_string(body.get_string_from_utf8())
		if typeof(data) == TYPE_DICTIONARY:
			var reached := int(data.get("max_reached_level", 0))
			if reached > max_reached_level:
				max_reached_level = reached
				progress_updated.emit()
		_report_busy = false
		call_deferred("_flush_report_queue")
		return

	if _is_transient_failure(result, response_code):
		_retry_or_drop_report(item, response_code)
		return

	# Erreur définitive : on abandonne ce niveau pour ne pas bloquer la file.
	_report_attempts = 0
	_report_busy = false
	push_warning("Impossible d'enregistrer la complétion (HTTP %d)." % response_code)
	call_deferred("_flush_report_queue")


# ---------------------------------------------------------------------------
# Navigation synchronisée.
# Le joueur 1 (maître) choisit ; le serveur relaie le changement de scène à
# tous les clients pour qu'ils restent sur le même écran.
# ---------------------------------------------------------------------------

# Client -> serveur : ouvre une scène de menu pour tout le monde.
@rpc("any_peer", "call_remote", "reliable")
func request_scene_change(scene_path: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if master_id != 0 and sender != master_id:
		return
	change_scene_remote.rpc(scene_path)


# Serveur -> clients : applique le changement de scène.
@rpc("authority", "call_remote", "reliable")
func change_scene_remote(scene_path: String) -> void:
	if not scene_path.begins_with("res://"):
		return
	get_tree().change_scene_to_file(scene_path)


# Client -> serveur : lance la partie sur la scène de niveau choisie.
@rpc("any_peer", "call_remote", "reliable")
func request_start_game(scene_code: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if master_id != 0 and sender != master_id:
		return

	# La partie n'est lancée que si les deux joueurs ont un compte connu et
	# différent. Cela couvre aussi le cas où les identités arriveraient après
	# la demande de lancement.
	if not accounts_verified_distinct():
		var reason: String
		if has_duplicate_accounts():
			reason = "Les deux sessions utilisent le même compte."
		else:
			reason = "Vérification des comptes en cours, réessaie dans un instant."
		start_game_refused.rpc_id(sender, reason)
		return

	if not select_scene(scene_code):
		return
	start_game_remote.rpc(scene_code, GAME_SCENE)


# Serveur -> client : refuse le lancement de la partie et explique pourquoi.
@rpc("authority", "call_remote", "reliable")
func start_game_refused(reason: String) -> void:
	start_refused.emit(reason)


# Serveur -> clients : mémorise le choix puis ouvre la scène de jeu.
@rpc("authority", "call_remote", "reliable")
func start_game_remote(scene_code: String, scene_path: String) -> void:
	if not select_scene(scene_code):
		return
	get_tree().change_scene_to_file(scene_path)
