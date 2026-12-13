extends Control
class_name Level
# Le vrai jeu : une copie identique tourne chez chaque joueur et sur le serveur.
# Il lit le choix dans Session, charge les 2 scènes (présent/passé) et place
# le 1er joueur connecté dans le présent, le 2e dans le passé.

enum Side {NONE, PRESENT, PAST}

# Les deux écrans du jeu, rendus dans des SubViewport.
@onready var present: SubViewport = $presentContainer/present
@onready var past: SubViewport = $pastContainer/past

# Les cadres qui affichent ces SubViewport à l'écran.
@onready var present_container: SubViewportContainer = $presentContainer
@onready var past_container: SubViewportContainer = $pastContainer

signal flag_changed(flag: String, added: bool)
signal flag_added(flag: String)
signal flag_removed(flag: String)

# Liste des flags actifs : le serveur fait autorité, les clients gardent un miroir.
# Autoritaire sur le serveur, miroir local sur les clients.
var flags: Array = []
var loading := false

# Pairs (côté serveur) ayant signalé que leur scène de niveau est prête.
var _ready_peers: Array[int] = []

# Empêche l'enchaînement automatique si un joueur se déconnecte pendant la
# petite pause entre deux niveaux.
var _advance_aborted := false

# Chrono de niveau (autorité serveur). Démarré au chargement, arrêté à la fin.
var _run_started_ms: int = 0
var _run_finished: bool = false
var shown_side: Level.Side = Side.NONE
var _camera_player: Player = null

const SELECTION_SCENE := "res://Scenes/level_select.tscn"

# Scène de niveau instanciée dans le SubViewport présent.
var present_world: Node

# Scène de niveau instanciée dans le SubViewport passé.
var past_world: Node

# ID réseau du joueur affecté au présent (0 = personne pour l'instant).
var present_id := 0

# ID réseau du joueur affecté au passé (0 = personne pour l'instant).
var past_id := 0

# Index du niveau actuellement chargé (0 = world_one, 1 = world_two, ...).
var current_level := 0


# Appelé au démarrage de la scène : prépare les écrans, charge le niveau choisi
# dans Session, puis branche la synchronisation réseau des flags.
func _ready() -> void:
	load_level(_selected_level())

	if multiplayer.is_server():
		multiplayer.peer_connected.connect(_on_peer_connected)
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		# Au cas où des joueurs seraient déjà connectés
		for id in multiplayer.get_peers():
			_on_peer_connected(id)
	else:
		_request_flags.rpc_id(1)  # Le client demande l'état des flags au serveur.



func reset_level():
	flags.clear()
	# On détache et libère les anciens mondes. `remove_child` les sort
	# immédiatement de l'arbre (donc de la physique et du rendu) ; le
	# `queue_free` ne fait que libérer la mémoire en fin de frame.
	for child in present.get_children():
		present.remove_child(child)
		child.queue_free()
	for child in past.get_children():
		past.remove_child(child)
		child.queue_free()
	# Important : on ne remplace PAS le World2D des SubViewports. Chaque
	# SubViewport possède déjà son propre World2D (présent et passé sont donc
	# bien séparés), et le remplacer à chaque niveau laissait l'ancien espace
	# physique traîner pendant la transition : collisions invisibles et état
	# résiduel d'un niveau sur l'autre. On garde le même espace, on retire
	# simplement tous les corps des anciens mondes.
	present_world = null
	past_world = null
	_camera_player = null
	_update_viewports()


# Index de la scène choisie dans le menu de sélection.
func _selected_level() -> int:
	Session.ensure_selected_scene()
	var level := Session.scene_index(Session.selected_scene_code)
	if not _is_valid_level(level):
		push_warning("Niveau sélectionné invalide (%d), retour au niveau 1." % level)
		return 0
	return level


func _is_valid_level(level: int) -> bool:
	if level < 0:
		return false
	return Session.has_scene(Session.scene_code_at(level))


# Point d'entrée public : choisit le niveau et le fait charger partout.
# Hors réseau (ou sur le serveur) le chargement est local. Sur un client, la
# demande part vers le serveur qui charge puis diffuse le même niveau à tous.
func load_level(level: int) -> void:
	if not _is_valid_level(level):
		push_error("Niveau invalide : %d" % level)
		return

	if Session.has_network_peer():
		if multiplayer.is_server():
			_load_level_remote.rpc(level)
		else:
			_request_level.rpc_id(1, level)
		return

	_load_level_local(level)


func _load_level_local(level: int) -> void:
	var scene_code := Session.scene_code_at(level)
	var paths: Array = Session.scene_paths(scene_code)
	if paths.size() < 2:
		push_error("Aucune scène branchée pour le niveau '%s'." % scene_code)
		return
	# Ne pas remplacer le niveau courant par une scène incomplète (par exemple
	# un niveau encore en construction dont la racine n'a pas le script World).
	if not _is_world_scene(str(paths[0])) or not _is_world_scene(str(paths[1])):
		push_error("La scène du niveau '%s' n'utilise pas le script World à sa racine." % scene_code)
		return

	reset_level()
	loading = false
	_advance_aborted = false
	_run_finished = false
	current_level = level
	present_world = _add_world(paths[0], "Present")
	past_world = _add_world(paths[1], "Past")
	# Un joueur vient d'être créé/reçu ou retiré : on réajuste l'écran visible.
	present_world.players_changed.connect(_on_world_players_changed)
	past_world.players_changed.connect(_on_world_players_changed)
	# Flags
	# PAST
	flag_changed.connect(past_world._on_flag_changed)
	past_world.connect("add_flag", _add_flag)
	past_world.connect("remove_flag", _remove_flag)
	# PRESENT
	flag_changed.connect(present_world._on_flag_changed)
	present_world.connect("add_flag", _add_flag)
	present_world.connect("remove_flag", _remove_flag)
	_update_viewports()

	# Départ du chrono (autorité serveur) : mesure le temps de la run du niveau.
	# Pas d'écriture en base au chargement : la complétion est enregistrée à la
	# fin avec le temps réel (voir _process).
	_run_started_ms = Time.get_ticks_msec()


# Charge une scène de niveau depuis son chemin et l'ajoute au bon SubViewport.
func _add_world(path: String, node_name: String) -> Node:
	var world: Node = (load(path) as PackedScene).instantiate()  # La scène devient un vrai node.
	world.name = node_name
	if node_name == "Past":
		past.add_child(world)
	else:
		present.add_child(world)
	return world


# Vérifie qu'une scène de niveau peut être pilotée par Level (racine World).
func _is_world_scene(path: String) -> bool:
	var scene := load(path) as PackedScene
	if scene == null:
		return false
	var instance := scene.instantiate()
	var valid := instance is World
	instance.free()
	return valid


func _local_player() -> Player:
	if multiplayer == null or not multiplayer.has_multiplayer_peer():
		return null
	for world in [present_world, past_world]:
		if world == null:
			continue
		# Le joueur peut être sous `start_portal` ou sous un nœud `Players`
		# dédié selon la façon dont le niveau a été construit.
		for node in world.find_children("*", "Player", true, false):
			var player := node as Player
			if player != null and player.is_multiplayer_authority():
				return player
	return null


func _local_side() -> Level.Side:
	var player := _local_player()
	if player == null:
		return Side.NONE
	# Le joueur peut être enfant direct de `start_portal` (deux niveaux
	# au-dessus) ou d'un nœud `Players` : on remonte les ancêtres jusqu'à
	# retrouver le monde qui le contient.
	var node := player.get_parent()
	while node != null:
		if node == present_world:
			return Side.PRESENT
		if node == past_world:
			return Side.PAST
		node = node.get_parent()
	return Side.NONE


func _on_world_players_changed() -> void:
	# Pendant le démontage de la scène (retour au menu), le niveau n'est plus
	# dans l'arbre et `multiplayer` devient null : on ignore ces signaux tardifs.
	if not is_inside_tree() or multiplayer == null:
		return
	_update_viewports()


func _update_viewports() -> void:
	if not is_inside_tree() or multiplayer == null:
		return
	var side := _local_side()
	if side != Side.NONE:
		shown_side = side
	present_container.visible = shown_side == Side.PRESENT
	past_container.visible = shown_side == Side.PAST

	# La caméra vit dans le joueur : elle doit être re-sélectionnée dans son
	# SubViewport après un changement de niveau (le joueur local est recréé).
	var player := _local_player()
	if player != _camera_player:
		_camera_player = player
		if player:
			player.call_deferred("refresh_camera")


func _on_peer_connected(_id: int) -> void:
	# Les rôles suivent Session : Joueur 1 = présent, Joueur 2 = passé.
	# On ne crée pas le joueur ici : à la connexion les clients sont encore au
	# menu et n'ont pas de scène de niveau. Ils demandent explicitement leur
	# joueur via `_request_spawn` une fois leur monde chargé, ce qui évite
	# d'envoyer des spawns vers des chemins de nœuds qui n'existent pas encore.
	_sync_player_roles()
	_update_viewports()


# Aligne les rôles de jeu sur les places du lobby. Un échange Joueur 1/Joueur 2
# dans le menu d'attente inverse donc aussi les rôles présent/passé.
func _sync_player_roles() -> void:
	present_id = Session.player1_id
	past_id = Session.player2_id


# Retire le joueur qui s'est déconnecté, quel que soit le monde où il était.
func _on_peer_disconnected(id: int) -> void:
	_ready_peers.erase(id)
	_advance_aborted = true
	if present_world:
		present_world._remove_player(id)
	if past_world:
		past_world._remove_player(id)
	_sync_player_roles()
	_update_viewports()

	# S'il reste un joueur, il ne peut pas continuer seul : le serveur le
	# renvoie au menu d'attente, où il attendra un nouveau partenaire.
	if multiplayer == null:
		return
	if multiplayer.is_server() and not multiplayer.get_peers().is_empty():
		loading = true  # Gèle l'avancement automatique de niveau côté serveur.
		Session.change_scene_remote.rpc(Session.WAITING_SCENE)


# Un monde demande à ajouter un flag : on transmet au changement centralisé.
func _add_flag(flag: String) -> void:
	_change_flag(flag, true)


# Un monde demande à retirer un flag : on transmet au changement centralisé.
func _remove_flag(flag: String) -> void:
	_change_flag(flag, false)


# Point d'entrée unique pour modifier un flag, côté serveur ou côté client.
func _change_flag(flag: String, added: bool) -> void:
	if flag.is_empty():
		return
	if multiplayer == null:
		return
	if multiplayer.is_server():
		_apply_flag(flag, added)
		if multiplayer.has_multiplayer_peer():
			_apply_flag_remote.rpc(flag, added)  # Le serveur diffuse aux clients.
	else:
		_request_flag.rpc_id(1, flag, added)  # Le client demande au serveur.


# Client -> serveur : demande d'ajout ou de retrait.
@rpc("any_peer", "call_remote", "reliable")
func _request_flag(flag: String, added: bool) -> void:
	if not multiplayer.is_server():
		return
	_change_flag(flag, added)


# Client -> serveur : demande de l'état courant à la connexion.
@rpc("any_peer", "call_remote", "reliable")
func _request_flags() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()  # Qui a envoyé la demande ?
	if sender == 0:
		return
	for flag in flags:
		_apply_flag_remote.rpc_id(sender, flag, true)


# Serveur -> clients : application autoritaire d'un événement.
@rpc("authority", "call_remote", "reliable")
func _apply_flag_remote(flag: String, added: bool) -> void:
	_apply_flag(flag, added)


# Met à jour la liste et notifie les scènes de niveau.
func _apply_flag(flag: String, added: bool) -> void:
	if added:
		if flags.has(flag):
			return
		flags.append(flag)
	else:
		if not flags.has(flag):
			return
		flags.erase(flag)

	
	flag_changed.emit(flag, added)
	if added:
		flag_added.emit(flag)
	else:
		flag_removed.emit(flag)


func _process(_delta: float) -> void:
	if loading or not present_world or not past_world:
		return
	# Le niveau peut survivre un court instant hors de l'arbre pendant un
	# changement de scène : `multiplayer` est alors null.
	if multiplayer == null:
		return
	# Seul le serveur décide du changement de niveau.
	if not multiplayer.is_server():
		return
	if present_world.get_finished() and past_world.get_finished():
		loading = true
		_advance_aborted = false
		# Enregistre la réussite une seule fois, avec le temps réel (ms).
		if not _run_finished:
			_run_finished = true
			var elapsed_ms := maxi(1, int(Time.get_ticks_msec() - _run_started_ms))
			Session.report_level_completed(Session.scene_code_at(current_level), elapsed_ms)
		var next_level: int = present_world.get_next_level()
		await get_tree().create_timer(2).timeout

		# Un joueur a quitté pendant la pause : on ne relance pas un niveau.
		if _advance_aborted:
			return

		# Prochaine scène branchée : on l'enchaîne. Sinon (fin du contenu
		# disponible), on revient au sélecteur au lieu de charger une scène
		# incomplète.
		if Session.has_scene(Session.scene_code_at(next_level)):
			_load_level_remote.rpc(next_level)
		else:
			_return_to_selection()


# Fin du contenu disponible : les clients retournent au sélecteur.
# Le serveur garde sa scène de niveau (il ne change jamais de scène lui-même)
# mais reste figé jusqu'au prochain chargement.
func _return_to_selection() -> void:
	if Session.has_network_peer():
		Session.change_scene_remote.rpc(SELECTION_SCENE)
	else:
		get_tree().change_scene_to_file(SELECTION_SCENE)


# Client -> serveur : signale que sa scène de niveau est chargée et demande le
# niveau choisi. On attend que TOUS les pairs connectés aient fait cette demande
# avant de diffuser le chargement : sinon les MultiplayerSpawner du serveur
# envoient des spawns vers des chemins ".../CubeSpawner" ou ".../PlayerSpawner"
# qui n'existent pas encore chez un client encore en train de changer de scène.
@rpc("any_peer", "call_remote", "reliable")
func _request_level(level: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if not _is_valid_level(level):
		push_error("Niveau demandé invalide : %d" % level)
		return

	if not _ready_peers.has(sender):
		_ready_peers.append(sender)

	for id in multiplayer.get_peers():
		if not _ready_peers.has(id):
			return  # Un client n'a pas encore instancié sa scène de niveau.

	_ready_peers.clear()
	_load_level_remote.rpc(level)


# Serveur -> clients : charge le niveau identique sur tous les pairs.
@rpc("authority", "call_local", "reliable")
func _load_level_remote(level: int) -> void:
	if not _is_valid_level(level):
		push_error("Niveau invalide : %d" % level)
		return
	_load_level_local(level)
	Session.select_scene(Session.scene_code_at(level))
	# Le client demande son joueur seulement une fois son nouveau monde prêt.
	if not multiplayer.is_server():
		_request_spawn.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _request_spawn() -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if id == 0:
		return
	# Relit les rôles au moment du spawn : si les joueurs ont été échangés dans
	# le menu d'attente, le Joueur 1 apparaît bien dans le présent et le
	# Joueur 2 dans le passé.
	_sync_player_roles()
	if id == present_id and present_world:
		present_world._spawn_player(id)
	elif id == past_id and past_world:
		past_world._spawn_player(id)
