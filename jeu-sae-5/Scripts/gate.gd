extends StaticBody2D
class_name Gate

@onready var animation_player: AnimationPlayer = $AnimationPlayer

@export var flag_id: String = ""

func _ready() -> void:
	animation_player.play("close")

func open_gate():
	if animation_player.is_playing():
		await animation_player.animation_finished
	animation_player.play("open")

func close_gate():
	if animation_player.is_playing():
		await animation_player.animation_finished
	animation_player.play("close")

func switch_gate(flag: String, added: bool):
	if flag != flag_id:
		return
	if added:
		open_gate()
	else:
		close_gate()
	
