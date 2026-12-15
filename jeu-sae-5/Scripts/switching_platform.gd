extends StaticBody2D
class_name  SwitchingPlatform

@onready var collision_shape: CollisionShape2D = $CollisionShape2D
@onready var tile_map: TileMapLayer = $TileMapLayer

@export var flag_id: String = ""
@export var x_lenght = 1
@export var y_lenght = 1
@export var air: bool = true

func _ready() -> void:
	if not air:
		turn_to_platform()
	else:
		turn_to_air()
	collision_shape.shape.size = Vector2(x_lenght, y_lenght) * 16
	collision_shape.position = Vector2(x_lenght, y_lenght) *8

func turn_to_platform() -> void:
	# set_deferred : la plateforme peut changer pendant un signal de physique
	# (plaque de pression), où Godot interdit de modifier une collision.
	collision_shape.set_deferred("disabled", false)
	modulate = Color("ffffffff")
	for x in range(x_lenght):
		for y in range(y_lenght):
			tile_map.set_cell(Vector2i(x, y), 0, Vector2i(7, 3))


func turn_to_air() -> void:
	# set_deferred : la plateforme peut changer pendant un signal de physique
	# (plaque de pression), où Godot interdit de modifier une collision.
	collision_shape.set_deferred("disabled", true)
	modulate = Color("ffffff46")
	for x in range(x_lenght):
		for y in range(y_lenght):
			tile_map.set_cell(Vector2i(x, y), 0, Vector2i(1, 2))


func switch_platform(flag: String, _added: bool) -> void:
	if flag != flag_id:
		return
	if not air:
		turn_to_air()
	else:
		turn_to_platform()
	air = not air
