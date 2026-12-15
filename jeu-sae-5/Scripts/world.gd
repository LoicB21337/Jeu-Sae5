extends Node2D
class_name World
# À attacher au nœud racine de chaque niveau, puis connecter les signaux.
# Chaque monde (passé / présent) définit sa propre scène de joueur via `player_scene`.

const CUBE_SCENE := preload("uid://b4fqnb8sicky2")

## Scène du joueur propre à ce monde (passé ou présent).
@export var player_scene: PackedScene
@export var next_level :int = 0

var finished := false
var count_finished := 0
var cubes

# Certains niveaux regroupent les joueurs dans un nœud `Players` dédié,
# d'autres les font apparaître directement dans le portail de départ.
@onready var players: Node = _players_container()
@onready var player_spawner: MultiplayerSpawner = $PlayerSpawner

signal add_flag(flag: String)
signal remove_flag(flag: String)
signal update(flag: String, added: bool)
# Émis après l'ajout ou le retrait d'un joueur : évite de recalculer la
# visibilité présent/passé à chaque frame dans Level._process.
signal players_changed


func _players_container() -> Node:
	var dedicated := get_node_or_null("Players")
	if dedicated != null:
		return dedicated
	return get_node_or_null("start_portal")


func _enter_tree() -> void:
	# Spawn personnalisé : le serveur et les clients exécutent `_create_player`
	# avec le même id, ce qui garantit une autorité identique des deux côtés.
	cubes = get_node_or_null("Cubes")
	var playerSpawner := get_node_or_null("PlayerSpawner") as MultiplayerSpawner
	if playerSpawner:
		playerSpawner.spawn_function = _create_player
	# Le cube est ajouté directement sous `Cubes`, qui est le `spawn_path` du
	# CubeSpawner : c'est la réplication automatique du spawner qui s'en
	# occupe. Il ne faut donc PAS lui donner `_spawn_cube` comme
	# `spawn_function` (celui-ci ajoute lui-même le nœud, ce qui le
	# dupliquerait si `spawn()` était utilisé).


func _ready() -> void:
	# Sur le serveur comme sur les clients : prévenir Level quand un joueur
	# arrive ou repart, pour qu'il mette à jour le bon SubViewport sans avoir
	# à scruter l'arbre à chaque frame.
	if players:
		players.child_entered_tree.connect(_on_player_tree_changed)
		players.child_exiting_tree.connect(_on_player_tree_changed)

	if not multiplayer.is_server():
		return
	# Le serveur réseau charge level.tscn dès son démarrage, donc avant que les
	# clients n'aient la scène de jeu. Un MultiplayerSpawner rejoue ses spawns
	# existants vers chaque nouveau pair : sans ce garde-fou, le cube est envoyé
	# à un client encore au menu principal, qui n'a pas le chemin
	# ".../CubeSpawner" et les spawns échouent.
	if Session.has_network_peer() and multiplayer.get_peers().is_empty():
		return
	_spawn_cube()


func _on_player_tree_changed(node: Node) -> void:
	if not node is Player:
		return
	# child_exiting_tree est émis avant le retrait effectif : on diffère pour
	# que _local_player() ne trouve plus l'ancien joueur.
	call_deferred("_emit_players_changed")


func _emit_players_changed() -> void:
	players_changed.emit()


func _spawn_player(id: int) -> void:
	if not multiplayer.is_server():
		return
	if player_spawner == null or players == null:
		push_error("World '%s' : PlayerSpawner/Players manquant." % name)
		return
	if player_scene == null:
		push_error("World '%s' : player_scene n'est pas défini." % name)
		return
	if players.has_node(str(id)):
		return
	player_spawner.spawn(id)


# Exécuté sur le serveur et sur chaque client avec le même id.
func _create_player(id: int) -> Node:
	var player := player_scene.instantiate() as Player
	player.name = str(id)
	# Autorité réseau explicite et identique sur tous les pairs.
	player.set_multiplayer_authority(id, true)
	player.terrain = get_node_or_null("world") as TileMapLayer
	return player


func _remove_player(id: int) -> void:
	if players == null:
		return
	var player := players.get_node_or_null(str(id))
	if player:
		player.queue_free()


func _spawn_cube() -> void:
	# Les niveaux en cours de construction peuvent ne pas encore avoir de
	# CubeSpawner : on ne bloque pas leur chargement pour autant.
	if cubes == null:
		return
	var cube := CUBE_SCENE.instantiate()
	cube.terrain = get_node_or_null("world") as TileMapLayer
	# `cubes` est le spawn_path du CubeSpawner : l'ajout déclenche la
	# réplication automatique vers les clients.
	cubes.add_child(cube, true)


func _on_death_zone_respawn_prop(prop: Node2D) -> void:
	if not multiplayer.is_server():
		return
	if not prop is Player:
		# Appelé depuis un signal de physique (zone de mort) : Godot interdit d'y
		# ajouter un corps physique. Le cube est donc créé juste après.
		_spawn_cube.call_deferred()

func _on_flag_changed(flag: String, added: bool):
	update.emit(flag, added)
 
func _send_add_flag(flag):
	add_flag.emit(flag)

func _send_remove_flag(flag: String):
	remove_flag.emit(flag)


func _on_level_finished() -> void:
	finished = true

func get_finished():
	return finished

func get_next_level():
	return next_level
