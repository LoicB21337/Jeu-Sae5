extends InteractiveObject
class_name InteractiveButton

@export_enum("up", "down", "left", "right") var animation = "down"
@export var need_pressing := false
@export var activation_time := 3

@onready var sprite: AnimatedSprite2D = $sprite

signal action_over(flag: String)

# Identifie l'activation en cours dans le mode minuterie. Un nouvel appui
# incrémente cet identifiant : seul le dernier timer doit désactiver le bouton.
var _activation_id := 0

func _ready() -> void:
	super._ready()
	sprite.animation = animation

func _on_area_2d_body_entered(body: Node2D) -> void:
	if not body is Player:
		return
	super._on_area_2d_body_entered(body)
	if !body.stop_interact.is_connected(_on_player_stop_interact):
		body.connect("stop_interact", _on_player_stop_interact)

func _on_area_2d_body_exited(body: Node2D) -> void:
	if not body is Player:
		return
	super._on_area_2d_body_exited(body)
	if body.stop_interact.is_connected(_on_player_stop_interact):
		_on_player_stop_interact(body)
		body.disconnect("stop_interact", _on_player_stop_interact)

func _on_player_interact(_player: CharacterBody2D) -> void:
	super._on_player_interact(_player)

	if need_pressing:
		# Mode maintien : le bouton reste enfoncé tant que la touche est pressée.
		sprite.stop()
		sprite.set_frame_and_progress(1, sprite.frame_progress)
		return

	# Mode minuterie : l'appui active le bouton pendant `activation_time`
	# secondes, puis le désactive. Un nouvel appui relance le compte à rebours.
	_activation_id += 1
	var activation := _activation_id
	sprite.stop()
	sprite.play(animation)
	await get_tree().create_timer(activation_time).timeout
	# Un appui plus récent a relancé le timer, ou le bouton a été libéré :
	# dans les deux cas on ne doit pas désactiver le flag.
	if activation != _activation_id or not is_inside_tree():
		return
	sprite.stop()
	sprite.set_frame_and_progress(0, 0.0)
	action_over.emit(flag)

func _on_player_stop_interact(_player: CharacterBody2D) -> void:
	if not need_pressing:
		return
	sprite.stop()
	sprite.set_frame_and_progress(0, 0.0)
	action_over.emit(flag)
