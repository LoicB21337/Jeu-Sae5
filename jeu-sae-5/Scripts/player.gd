extends CharacterBody2D
class_name Player


@export var SPEED = 300.0
@export var JUMP_VELOCITY = -300.0
@export var CLIMB_SPEED = 100.0
@export var sync_position := Vector2.ZERO

const PUSH_FORCE = 20
const MIN_PUSH_FORCE = 15

const ICE_SURFACE_ID := 1
const GROUND_ACCEL := 4000.0
const GROUND_FRICTION := 4000.0
const ICE_ACCEL := 250.0
const ICE_FRICTION := 90.0

var paused := false
var locked := false
var terrain: TileMapLayer = null
var sliding := false
# Échelle actuellement en contact, mise à jour par les signaux de l'Area2D.
# Évite un get_overlapping_areas() (allocation) à chaque frame physique.
var _current_ladder: Ladder = null

signal interact(player: CharacterBody2D)
signal stop_interact(player: CharacterBody2D)

@onready var sprite: AnimatedSprite2D = $sprite
@onready var pause_menu: CanvasLayer = $pause_menu
@onready var camera: Camera2D = $camera
@onready var ladder_detector: Area2D = $LadderDetector
@onready var hitbox: CollisionShape2D = $hitbox
@onready var finite_state_machine: Node = $FiniteStateMachine

func _ready() -> void:
	sync_position = position
	ladder_detector.area_entered.connect(_on_ladder_area_entered)
	ladder_detector.area_exited.connect(_on_ladder_area_exited)
	_current_ladder = _find_ladder()
	if is_multiplayer_authority():
		refresh_camera.call_deferred()
		finite_state_machine.process_mode = Node.PROCESS_MODE_INHERIT
	else:
		camera.enabled = false
		finite_state_machine.process_mode = Node.PROCESS_MODE_DISABLED

func refresh_camera() -> void:
	if not is_multiplayer_authority():
		return
	camera.enabled = true
	camera.make_current()

func can_climb() -> bool:
	return current_ladder() != null


func current_ladder() -> Ladder:
	# Filet de sécurité si l'échelle a été libérée sans que area_exited n'arrive.
	if _current_ladder != null and not is_instance_valid(_current_ladder):
		_current_ladder = null
	return _current_ladder


func _find_ladder() -> Ladder:
	for area in ladder_detector.get_overlapping_areas():
		if area is Ladder:
			return area
	return null


func _on_ladder_area_entered(area: Area2D) -> void:
	if area is Ladder:
		_current_ladder = area


func _on_ladder_area_exited(area: Area2D) -> void:
	if area != _current_ladder:
		return
	# Plusieurs échelles peuvent se chevaucher : on relance un scan uniquement
	# à la sortie, pas à chaque frame.
	_current_ladder = _find_ladder()

func get_feet_offset() -> float:
	var rect := hitbox.shape as RectangleShape2D
	return hitbox.position.y + rect.size.y * 0.5

func get_feet_y() -> float:
	return global_position.y + get_feet_offset()

func is_on_ice() -> bool:
	return sliding

func horizontal_move(delta: float, direction: float) -> void:
	if direction != 0.0:
		var accel := ICE_ACCEL if sliding else GROUND_ACCEL
		velocity.x = move_toward(velocity.x, direction * SPEED, accel * delta)
	else:
		var friction := ICE_FRICTION if sliding else GROUND_FRICTION
		velocity.x = move_toward(velocity.x, 0.0, friction * delta)

func _probe_ice() -> bool:
	if terrain == null or terrain.tile_set == null:
		return false
	var rect := hitbox.shape as RectangleShape2D
	if rect == null:
		return false
	var half_width := rect.size.x * 0.5 - 2.0
	var probe_y := global_position.y + get_feet_offset() + 2.0
	for x in [global_position.x - half_width, global_position.x + half_width]:
		var cell := terrain.local_to_map(terrain.to_local(Vector2(x, probe_y)))
		var data := terrain.get_cell_tile_data(cell)
		if data != null and _tile_is_ice(data):
			return true
	return false

func _tile_is_ice(data: TileData) -> bool:
	var tile_set := terrain.tile_set
	if tile_set == null or tile_set.get_custom_data_layers_count() == 0:
		return false
	var layer_name := tile_set.get_custom_data_layer_name(0)
	return int(data.get_custom_data(layer_name)) == ICE_SURFACE_ID

# Peut-on commencer à monter ? (il reste de la place au-dessus)
func can_climb_up() -> bool:
	var ladder := current_ladder()
	return ladder != null and get_feet_y() > ladder.get_top_surface_y() + 1.0

# Peut-on descendre ? (on est au niveau du haut de l'échelle)
func can_climb_down() -> bool:
	var ladder := current_ladder()
	return ladder != null and get_feet_y() <= ladder.get_top_surface_y() + 1.0

# L'autorité réseau est attribuée par le World au moment du spawn
# (voir World._create_player), de façon identique sur tous les pairs.


func _process(delta: float) -> void:
	if is_multiplayer_authority():
		return
	position = position.lerp(sync_position, 1.0 - exp(-delta * 20.0))


func _physics_process(_delta: float) -> void:
	if not is_multiplayer_authority():
		return
	if paused or locked:
		sync_position = position
		return
	
	move_and_slide()

	if is_on_floor():
		sliding = _probe_ice()

	sync_position = position

	for i in get_slide_collision_count():
		var c = get_slide_collision(i)
		if c.get_collider() is RigidBody2D:
			var push_force = (PUSH_FORCE * velocity.length() / SPEED) + MIN_PUSH_FORCE
			var vector = -c.get_normal() * push_force
			if vector.y > 0:
				vector.y = 0
			_request_push.rpc_id(1, c.get_collider().get_path(), vector)

func _input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event.is_action_pressed("interact"):
		interact.emit(self)
	if event.is_action_released("interact"):
		stop_interact.emit(self)
	if event.is_action_pressed("pause"):
		pause_menu.visible = not paused
		paused = not paused


@rpc("any_peer", "call_remote", "unreliable")
func _request_push(cube_path: NodePath, impulse: Vector2) -> void:
	if not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	var cube := get_node_or_null(cube_path) as RigidBody2D
	if cube:
		cube.apply_central_impulse(impulse.limit_length(200.0))
