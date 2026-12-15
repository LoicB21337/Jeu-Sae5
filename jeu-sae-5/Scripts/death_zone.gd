extends Area2D

@onready var timer: Timer = $Timer
@onready var players: Node2D = $"../start_portal"
@onready var world: Node2D = $".."

@export var delay := 0.5

signal respawn_prop(prop: Node2D)

var player


func _ready() -> void:
	timer.wait_time = delay


func _on_body_entered(body: Node2D) -> void:
	if body is Player:
		player = body
		timer.start()
	elif body is RigidBody2D and multiplayer.is_server():
		body.queue_free()
		respawn_prop.emit(body)


func _on_timer_timeout() -> void:
	if player == null or not is_instance_valid(player):
		return
	# Réapparaître à l'endroit où le joueur a été spawné : sous `start_portal`
	# dans les anciens niveaux, sous un nœud `Players` dans les nouveaux.
	var spawn: Node2D = players
	var parent: Node = player.get_parent()
	if parent is Node2D:
		spawn = parent as Node2D
	if spawn == null:
		return
	# On utilise la position globale du conteneur, jamais sa position locale :
	# sinon le joueur réapparaissait décalé et tombait hors de la map.
	player.global_position = spawn.global_position
	player.velocity = Vector2.ZERO
	player.rotation = 0.0
	player.scale = Vector2.ONE
	# Les copies distantes du joueur suivent `sync_position` : il faut le
	# remettre à jour tout de suite, sinon elles continuent d'interpoler vers
	# l'ancienne position (dans le vide) pendant un moment.
	player.sync_position = player.position
