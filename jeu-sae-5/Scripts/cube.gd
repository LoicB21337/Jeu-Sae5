extends RigidBody2D

const ICE_SURFACE_ID := 1
const NORMAL_FRICTION := 0.7
const ICE_FRICTION := 0.05

# État autoritatif (serveur) répliqué vers les clients.
# On ne synchronise PAS directement `position`/`rotation` : sur un RigidBody2D,
# écrire la transform hors de _integrate_forces déplace le nœud (sprite) mais
# pas le corps physique (hitbox). On applique donc l'état dans _integrate_forces.
@export var sync_position := Vector2.ZERO
@export var sync_rotation := 0.0
@export var sync_linear_velocity := Vector2.ZERO
@export var sync_angular_velocity := 0.0

var terrain: TileMapLayer = null
var _material: PhysicsMaterial = null
var _on_ice := false

@onready var collision_shape: CollisionShape2D = $CollisionShape2D

func _ready() -> void:
	sync_position = position
	sync_rotation = rotation
	if terrain == null:
		var ancestor: Node = self
		while ancestor != null:
			var found := ancestor.get_node_or_null("world") as TileMapLayer
			if found != null:
				terrain = found
				break
			ancestor = ancestor.get_parent()
	if physics_material_override:
		_material = physics_material_override.duplicate() as PhysicsMaterial
		physics_material_override = _material
	# Côté client : on désactive l'intégration physique locale (pas de double
	# simulation) et on applique uniquement l'état reçu du serveur.
	# Côté serveur : intégration normale, le serveur fait autorité.
	if not multiplayer.is_server():
		custom_integrator = true

func _physics_process(_delta: float) -> void:
	if not multiplayer.is_server() or _material == null:
		return
	var ice := _probe_ice()
	if ice != _on_ice:
		_on_ice = ice
		_material.friction = ICE_FRICTION if ice else NORMAL_FRICTION

func _probe_ice() -> bool:
	if terrain == null or terrain.tile_set == null:
		return false
	var rect := collision_shape.shape as RectangleShape2D
	if rect == null:
		return false
	var half := rect.size * 0.5
	var aabb_half := Vector2(
		absf(cos(rotation)) * half.x + absf(sin(rotation)) * half.y,
		absf(sin(rotation)) * half.x + absf(cos(rotation)) * half.y)
	var probe_y := global_position.y + aabb_half.y + 2.0
	for x in [global_position.x - aabb_half.x * 0.6, global_position.x + aabb_half.x * 0.6]:
		var cell := terrain.local_to_map(terrain.to_local(Vector2(x, probe_y)))
		var data := terrain.get_cell_tile_data(cell)
		if data != null and _tile_is_ice(data):
			return true
	return false

func _tile_is_ice(data: TileData) -> bool:
	if terrain.tile_set.get_custom_data_layers_count() == 0:
		return false
	var layer_name := terrain.tile_set.get_custom_data_layer_name(0)
	return int(data.get_custom_data(layer_name)) == ICE_SURFACE_ID

func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if multiplayer.is_server():
		# Le serveur simule la physique et publie l'état autoritatif.
		sync_position = state.transform.origin
		sync_rotation = state.transform.get_rotation()
		sync_linear_velocity = state.linear_velocity
		sync_angular_velocity = state.angular_velocity
	else:
		# Client : on applique l'état du serveur directement sur le corps
		# physique (transform + vitesses) pour garder hitbox et sprite alignés.
		var t := state.transform
		t.origin = sync_position
		t.x = Vector2(cos(sync_rotation), sin(sync_rotation))
		t.y = Vector2(-sin(sync_rotation), cos(sync_rotation))
		state.transform = t
		state.linear_velocity = sync_linear_velocity
		state.angular_velocity = sync_angular_velocity
