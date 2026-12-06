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
var shown_side: Level.Side = Side.NONE
var _camera_player: Player = null

const LEVELS := [
		["res://Scenes/world_one_present.tscn", "res://Scenes/world_one_past.tscn"],
		["res://Scenes/world_two_present.tscn", "res://Scenes/world_two_past.tscn"],
		["res://Scenes/world_three_present.tscn", "res://Scenes/world_three_past.tscn"],
		["res://Scenes/world_four_present.tscn", "res://Scenes/world_four_past.tscn"],
		["res://Scenes/world_five_present.tscn", "res://Scenes/world_five_past.tscn"],
		["res://Scenes/world_six_present.tscn", "res://Scenes/world_six_past.tscn"]
	]

# Scène de niveau instanciée dans le SubViewport présent.
var present_world: Node

# Scène de niveau instanciée dans le SubViewport passé.
var past_world: Node

# ID réseau du joueur affecté au présent (0 = personne pour l'instant).
var present_id := 0

# ID réseau du joueur affecté au passé (0 = personne pour l'instant).
var past_id := 0


# Appelé au démarrage de la scène : prépare les écrans, charge le niveau choisi
# dans Session, puis branche la synchronisation réseau des flags.
func _ready() -> void:
	load_level(0)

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
	for child in present.get_children():
		present.remove_child(child)
		child.queue_free()
	for child in past.get_children():
		past.remove_child(child)
		child.queue_free()
	present.world_2d = World2D.new()
	past.world_2d = World2D.new()
	present_world = null
	past_world = null
	_camera_player = null


func load_level(level: int) -> void:
	reset_level()
	var paths: Array = LEVELS[level]
	present_world = _add_world(paths[0], "Present")
	past_world = _add_world(paths[1], "Past")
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


# Charge une scène de niveau depuis son chemin et l'ajoute au bon SubViewport.
func _add_world(path: String, node_name: String) -> Node:
	var world: Node = (load(path) as PackedScene).instantiate()  # La scène devient un vrai node.
	world.name = node_name
	if node_name == "Past":
		past.add_child(world)
	else:
		present.add_child(world)
	return world


func _local_player() -> Player:
	if not multiplayer.has_multiplayer_peer():
		return null
	for world in [present_world, past_world]:
		if world == null:
			continue
		var portal: Node = world.get_node_or_null("start_portal")
		if portal == null:
			continue
		for c in portal.get_children():
			if c is Player and c.is_multiplayer_authority():
				return c as Player
	return null


func _local_side() -> Level.Side:
	var player := _local_player()
	if player == null:
		return Side.NONE
	var portal := player.get_parent()
	if portal == null:
		return Side.NONE
	var world := portal.get_parent()
	if world == present_world:
		return Side.PRESENT
	if world == past_world:
		return Side.PAST
	return Side.NONE


func _update_viewports() -> void:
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


func _on_peer_connected(id: int) -> void:
	# 1er joueur -> présent, 2e joueur -> passé
	if present_id == 0:
		present_id = id
		present_world._spawn_player(id)
	elif past_id == 0:
		past_id = id
		past_world._spawn_player(id)


# Retire le joueur qui s'est déconnecté du monde où il était.
func _on_peer_disconnected(id: int) -> void:
	if id == present_id:
		present_id = 0
		present_world._remove_player(id)
	elif id == past_id:
		past_id = 0
		past_world._remove_player(id)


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
	_update_viewports()
	if loading or not present_world or not past_world:
		return
	# Seul le serveur décide du changement de niveau.
	if not multiplayer.is_server():
		return
	if present_world.get_finished() and past_world.get_finished():
		loading = true
		var next_level: int = present_world.get_next_level()
		await get_tree().create_timer(2).timeout
		_load_level_remote.rpc(next_level)
		loading = false


@rpc("authority", "call_local", "reliable")
func _load_level_remote(level: int) -> void:
	if level < 0 or level >= LEVELS.size():
		push_error("Niveau invalide : %d" % level)
		return
	load_level(level)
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
	if id == present_id and present_world:
		present_world._spawn_player(id)
	elif id == past_id and past_world:
		past_world._spawn_player(id)
