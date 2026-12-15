extends Node2D

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var hitbox: CollisionShape2D = $CollisionShape2D

@export var ACTIVATION_NUMBER := 2

var portal_flag_count := 0

signal level_finished()

# Évite de rejouer l'animation/le signal si le joueur retouche le portail.
var _used := false


func _ready() -> void:
	sprite.animation_finished.connect(_on_sprite_animation_finished)
	hide()
	hitbox.disabled = true


func _on_portal_used(node: Node2D) -> void:
	if _used or not is_node_ready() or not node is Player:
		return
	# Seul le client qui contrôle le joueur déclenche la fin du niveau. Les
	# autres pairs ne doivent ni figer ni rétrécir leur copie du joueur, ni
	# compter le niveau une seconde fois.
	if not node.is_multiplayer_authority():
		return

	_used = true
	node.locked = true
	node.sprite.play("idle")
	var tween := create_tween()
	var tween2 := create_tween()
	var tween3 := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).tween_property(node, "rotation", 360, 10)
	tween2.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).tween_property(node, "scale", Vector2.ZERO, 2)
	tween3.set_trans(Tween.TRANS_LINEAR).set_ease(Tween.EASE_IN).tween_property(node, "global_position", position, 2)
	sprite.stop()
	sprite.play("use")

	# On prévient explicitement le serveur : il ne dépend plus de la position
	# interpolée de sa copie du joueur (petite zone + latence = détection
	# aléatoire selon qui entre en premier).
	if multiplayer.is_server():
		level_finished.emit()
	else:
		_notify_level_finished.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _notify_level_finished() -> void:
	if not multiplayer.is_server():
		return
	level_finished.emit()


func _on_sprite_animation_finished() -> void:
	if sprite.animation == "use":
		sprite.play("idle")


func on_flag_received(flag: String, added: bool):
	if flag.begins_with("end_portal"):
		if added:
			portal_flag_count += 1
		elif not added:
			portal_flag_count -= 1
	if portal_flag_count >= ACTIVATION_NUMBER:
		show()
		# set_deferred : le drapeau peut venir d'une plaque de pression, donc d'un
		# signal de physique, où Godot interdit de modifier une collision.
		hitbox.set_deferred("disabled", false)
