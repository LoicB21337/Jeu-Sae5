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

	var id := int(config.get_value("player", "id", 0))
	var name := str(config.get_value("player", "name", ""))
	if id > 0 and not name.is_empty():
		player_id = id
		player_name = name


func _ready() -> void:
	_load_session()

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
	apply_lobby_state.rpc(player1_id, player2_id, master_id, layout_swapped)


# --- RPC ----------------------------------------------------------------

# Client -> serveur : demande l'état courant (à l'ouverture du menu d'attente).
@rpc("any_peer", "call_remote", "reliable")
func request_lobby_state() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	apply_lobby_state.rpc_id(sender, player1_id, player2_id, master_id, layout_swapped)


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
func apply_lobby_state(p1_id: int, p2_id: int, new_master_id: int, swapped: bool) -> void:
	player1_id = p1_id
	player2_id = p2_id
	master_id = new_master_id
	layout_swapped = swapped

	var local_id := multiplayer.get_unique_id()
	if local_id == p1_id:
		player_slot = 1
	elif local_id == p2_id:
		player_slot = 2
	else:
		player_slot = 0

	lobby_state_changed.emit(p1_id != 0, p2_id != 0, local_id == new_master_id, swapped)


# Réinitialise l'état local (appelé en quittant la salle).
func reset_lobby() -> void:
	_players.clear()
	player1_id = 0
	player2_id = 0
	master_id = 0
	layout_swapped = false
	player_slot = 0
# ---------------------------------------------------------------------------
# Session est un "autoload" : créé au lancement du jeu, il n'est jamais détruit
# quand on change de scène. C'est le carnet commun au menu, à la sélection,
# au niveau et (plus tard) au serveur.
# ---------------------------------------------------------------------------


# Monde choisi dans la barre du haut (0 = Monde 1, 1 = Monde 2, 2 = Monde 3).
# Écrit par le bouton Lancer, lu par level.gd au démarrage.
var selected_world: int = 0

# Niveau choisi dans la grille (0 = première case, 5 = sixième case).
# Écrit par le bouton Lancer, lu par level.gd au démarrage.
var selected_level: int = 0

# Progression en mémoire pour l'instant (à sauvegarder côté serveur plus tard).
const WORLD_COUNT := 3

# Nombre de cartes par monde : sert de référence pour la progression.
const LEVELS_PER_WORLD := 6

# Quels niveaux sont terminés : clé = monde, valeur = 6 booléens.
var completed: Dictionary = {
	0: [false, false, false, false, false, false],
	1: [false, false, false, false, false, false],
	2: [false, false, false, false, false, false],
}


# Le Monde 1 est toujours ouvert ; les suivants s'ouvrent quand tous les
# niveaux du monde précédent sont terminés.
func is_world_unlocked(world: int) -> bool:
	if world == 0:
		return true
	for done in completed[world - 1]:  # done = ce niveau est-il terminé ?
		if not done:
			return false
	return true


# Le niveau 1 est toujours ouvert ; le niveau N s'ouvre quand N-1 est terminé.
func is_level_unlocked(world: int, level: int) -> bool:
	if not is_world_unlocked(world):
		return false
	if level == 0:
		return true
	return completed[world][level - 1]


# Marque un niveau comme terminé (à appeler quand le portail de fin est atteint).
func mark_completed(world: int, level: int) -> void:
	completed[world][level] = true


# Renvoie la liste des niveaux terminés d'un monde, utile à l'affichage.
func get_completed_levels(world: int) -> Array:
	return completed[world]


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


# Client -> serveur : lance la partie sur le niveau choisi.
@rpc("any_peer", "call_remote", "reliable")
func request_start_game(world: int, level: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if master_id != 0 and sender != master_id:
		return
	selected_world = world
	selected_level = level
	start_game_remote.rpc(world, level, GAME_SCENE)


# Serveur -> clients : mémorise le choix puis ouvre la scène de jeu.
@rpc("authority", "call_remote", "reliable")
func start_game_remote(world: int, level: int, scene_path: String) -> void:
	selected_world = world
	selected_level = level
	get_tree().change_scene_to_file(scene_path)
