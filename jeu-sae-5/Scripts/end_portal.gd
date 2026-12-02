extends Node2D

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var hitbox: CollisionShape2D = $CollisionShape2D

@export var flagID := "end_portal"

signal level_finished()

func _ready() -> void:
	sprite.animation_finished.connect(_on_sprite_animation_finished)
	hide()
	hitbox.disabled = true
	


func _on_portal_used(node: Node2D) -> void:
	var tween = create_tween()
	var tween2 = create_tween()
	if not is_node_ready() or not node is Player:
		return
	else:
		node.paused = true
		node.sprite.play("idle")
		tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).tween_property(node, "rotation", 180, 20)
		tween2.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT).tween_property(node, "scale", Vector2.ZERO, 2)
	sprite.stop()
	sprite.play("use")
	level_finished.emit()
	await tween2.finished
	


func _on_sprite_animation_finished() -> void:
	if sprite.animation == "use":
		sprite.play("idle")


func switch_portal(flag: String):
	if flag!=flagID:
		return

	if visible:
		hide()
		hitbox.disabled = true
	else:
		show()
		hitbox.disabled = false
