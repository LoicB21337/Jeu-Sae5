extends RigidBody2D

# État autoritatif (serveur) répliqué vers les clients.
# On ne synchronise PAS directement `position`/`rotation` : sur un RigidBody2D,
# écrire la transform hors de _integrate_forces déplace le nœud (sprite) mais
# pas le corps physique (hitbox). On applique donc l'état dans _integrate_forces.
@export var sync_position := Vector2.ZERO
@export var sync_rotation := 0.0
@export var sync_linear_velocity := Vector2.ZERO
@export var sync_angular_velocity := 0.0

func _ready() -> void:
	sync_position = position
	sync_rotation = rotation
	# Côté client : on désactive l'intégration physique locale (pas de double
	# simulation) et on applique uniquement l'état reçu du serveur.
	# Côté serveur : intégration normale, le serveur fait autorité.
	if not multiplayer.is_server():
		custom_integrator = true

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
