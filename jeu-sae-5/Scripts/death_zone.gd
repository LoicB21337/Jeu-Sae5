extends Area2D

@onready var timer: Timer = $Timer
@onready var players: Node2D = $"../start_portal"
@onready var world: Node2D = $".."

signal respawn_prop(prop: Node2D)

var player


func _on_body_entered(body: Node2D) -> void:
	if body is Player:
		player = body
		timer.start()
	elif body is RigidBody2D and multiplayer.is_server():
		body.queue_free()
		respawn_prop.emit(body)


func _on_timer_timeout() -> void:
	if player == null or not is_instance_valid(player) or players == null:
		return
	# Le joueur est généralement enfant de `start_portal` (spawn_path du
	# PlayerSpawner), mais certains niveaux le placent sous un autre nœud.
	# On utilise donc la position globale du portail, jamais sa position
	# locale : sinon le joueur réapparaissait décalé et tombait hors de la map.
	player.global_position = players.global_position
	player.velocity = Vector2.ZERO
	player.rotation = 0.0
	player.scale = Vector2.ONE
	# Les copies distantes du joueur suivent `sync_position` : il faut le
	# remettre à jour tout de suite, sinon elles continuent d'interpoler vers
	# l'ancienne position (dans le vide) pendant un moment.
	player.sync_position = player.position
