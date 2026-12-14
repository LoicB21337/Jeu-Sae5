extends Control
# Écran de sélection : il ne charge aucun niveau, il choisit juste une scène
# et la confie à Session avant d'ouvrir level.tscn.
#
# La liste des mondes/niveaux vient de la base (via Session.levels). L'écran
# s'adapte donc automatiquement quand des niveaux sont ajoutés : il y a
# 3 niveaux par monde, et un onglet par monde présent en base.

# Nombre d'onglets de mondes disponibles dans la scène.
const WORLD_TABS := 3

# Nombre de niveaux affichés par monde (règle actuelle du jeu).
const LEVELS_PER_WORLD := 3

# Fond affiché derrière la grille selon le monde sélectionné.
# On instancie les scènes de fond complètes pour réutiliser tous les calques/assets.
const WORLD_BACKGROUNDS := [
	preload("res://Scenes/background_layer_one.tscn"),
	preload("res://Scenes/background_layer_two.tscn"),
	preload("res://Scenes/background_layer_three.tscn"),
]

# Onglet actuellement actif dans la barre du haut.
var current_world: int = 0

# Case actuellement sélectionnée dans la grille (0 à 2).
var current_level: int = 0

# Couleurs des boîtes de niveaux (identiques au panneau des options).
const CARD_BG := Color(0.06, 0.07, 0.12, 0.8)
const CARD_BG_SELECTED := Color(0.14, 0.16, 0.26, 0.92)
const CARD_BORDER := Color(0.78, 0.74, 0.62, 0.45)
const CARD_BORDER_SELECTED := Color(1, 0.92, 0.65, 1)

# Conteneur du fond affiché derrière la grille.
@onready var background: Control = $Background

# Instance de fond actuellement affichée.
var background_instance: Node = null

# Les trois boutons de la barre des mondes.
@onready var world_buttons: Array[Button] = [
	$Main/WorldBar/WorldTabs/World1,
	$Main/WorldBar/WorldTabs/World2,
	$Main/WorldBar/WorldTabs/World3,
]

# Petits cadenas affichés sur les mondes encore verrouillés.
# Le Monde 1 n'en a pas : il est toujours ouvert.
@onready var world_locks: Dictionary = {
	1: $Main/WorldBar/WorldTabs/World2/Lock,
	2: $Main/WorldBar/WorldTabs/World3/Lock,
}

# Cartes de la grille. Seules les trois premières servent aujourd'hui ; les
# autres restent dans la scène mais sont masquées.
@onready var level_buttons: Array[Button] = [
	$Main/GridCenter/Grid/Level1,
	$Main/GridCenter/Grid/Level2,
	$Main/GridCenter/Grid/Level3,
	$Main/GridCenter/Grid/Level4,
	$Main/GridCenter/Grid/Level5,
	$Main/GridCenter/Grid/Level6,
]

# Cadenas affichés sur les niveaux encore verrouillés.
@onready var level_locks: Array[TextureRect] = [
	$Main/GridCenter/Grid/Level1/Lock,
	$Main/GridCenter/Grid/Level2/Lock,
	$Main/GridCenter/Grid/Level3/Lock,
	$Main/GridCenter/Grid/Level4/Lock,
	$Main/GridCenter/Grid/Level5/Lock,
	$Main/GridCenter/Grid/Level6/Lock,
]

# Styles dupliqués par carte : permet de changer la bordure de la carte choisie.
var card_styles: Array = []

# Message d'aide en bas de l'écran (verrous, instruction...).
@onready var hint: Label = $Main/Bottom/Hint

# Bouton qui lance la partie : c'est lui qui ouvre level.tscn.
@onready var launch: Button = $Main/Bottom/Launch

# Bouton de retour vers le menu d'attente.
@onready var back: Button = $Main/Bottom/Back


# Branche les clics et applique l'affichage initial quand l'écran démarre.
func _ready() -> void:
	for i in range(WORLD_TABS):
		var world_index: int = i  # Copie de i : sinon les lambdas partageraient la dernière valeur.
		world_buttons[i].pressed.connect(func(): select_world(world_index))

	for i in range(level_buttons.size()):
		var index: int = i
		level_buttons[i].pressed.connect(func(): select_level(index))

		# Chaque carte reçoit sa propre copie du style pour pouvoir la surligner.
		var base_style := level_buttons[i].get_theme_stylebox("normal")
		if base_style:
			var style := base_style.duplicate() as StyleBoxFlat
			if style:
				level_buttons[i].add_theme_stylebox_override("normal", style)
				card_styles.append(style)
			else:
				card_styles.append(null)
		else:
			card_styles.append(null)

	launch.pressed.connect(on_launch_pressed)
	back.pressed.connect(on_back_pressed)

	# La progression peut arriver après l'ouverture de l'écran (requête HTTP).
	if not Session.progress_updated.is_connected(refresh):
		Session.progress_updated.connect(refresh)
	if not Session.lobby_state_changed.is_connected(_on_lobby_state_changed):
		Session.lobby_state_changed.connect(_on_lobby_state_changed)

	# Reprend le dernier niveau choisi s'il est encore valide, sinon le niveau
	# le plus avancé atteint par le duo.
	var selected := Session.level_info_for_scene(Session.selected_scene_code)
	if selected.is_empty():
		selected = Session.level_info_for_scene(Session.latest_available_scene())
	if not selected.is_empty():
		current_world = maxi(0, int(selected.get("world_display_order", 1)) - 1)
		current_level = maxi(0, int(selected.get("level_number", 1)) - 1)

	Session.refresh_progress()
	refresh()


func _on_lobby_state_changed(_p1: bool, _p2: bool, _local_is_master: bool, _swapped: bool) -> void:
	# Les identifiants des joueurs peuvent être arrivés après l'ouverture.
	Session.refresh_progress()
	refresh()


# Change de monde et sélectionne le premier niveau par défaut.
# Seul le joueur 1 (maître) peut modifier la sélection.
func select_world(world: int) -> void:
	if not Session.is_local_master():
		return
	if world < 0 or world >= WORLD_TABS:
		return
	# Monde présent en base/données : on le sélectionne (même s'il est verrouillé,
	# refresh() gérera l'affichage). Monde absent : on l'affiche quand même
	# comme placeholder (monde pas encore fini).
	current_world = world
	current_level = 0
	refresh()


# Sélectionne une case de la grille et la fait apparaître en blanc.
# Note : cliquer une carte ne lance pas le jeu, il faut ensuite cliquer Lancer.
func select_level(level: int) -> void:
	if not Session.is_local_master():
		return
	if Session.level_info(current_world, level).is_empty():
		return
	current_level = level
	refresh()


# Redessine tout l'écran : verrous, couleurs, textes et bouton Lancer.
func refresh() -> void:
	if not is_inside_tree() or background == null:
		return
	# Seul le joueur 1 peut manipuler le sélecteur ; le joueur 2 voit les
	# cartes mais tous ses boutons restent désactivés.
	var can_control: bool = Session.is_local_master()

	# Sécurité : index dans la plage des onglets.
	if current_world < 0 or current_world >= WORLD_TABS:
		current_world = _first_world()

	_apply_world_background(current_world)

	# --- Onglets des mondes ---
	for world in range(WORLD_TABS):
		var button: Button = world_buttons[world]
		var exists: bool = Session.has_world(world)
		button.visible = true
		if not exists:
			# Monde prévu mais pas encore en base/données : visible mais pas jouable.
			button.text = "Monde %d" % (world + 1)
			button.disabled = not can_control
			button.modulate = Color.WHITE if world == current_world else Color(0.6, 0.6, 0.6)
			if world_locks.has(world):
				world_locks[world].visible = true
			continue

		var open: bool = Session.is_world_unlocked(world)
		button.text = Session.world_name(world)
		# Monde sélectionnable pour pouvoir le consulter, même s'il est verrouillé / pas fini.
		button.disabled = not can_control
		button.modulate = Color.WHITE if world == current_world else Color(0.6, 0.6, 0.6)
		if world_locks.has(world):
			world_locks[world].visible = not open

	# --- Cartes des niveaux ---
	var world_level_count := Session.world_levels(current_world).size()
	if world_level_count == 0:
		current_level = 0
	elif current_level >= world_level_count:
		current_level = world_level_count - 1

	for i in level_buttons.size():
		var button: Button = level_buttons[i]
		var lock: TextureRect = level_locks[i]
		var has_style := i < card_styles.size() and card_styles[i] != null

		# Seules les LEVELS_PER_WORLD premières cartes sont utilisées.
		if i >= LEVELS_PER_WORLD:
			button.visible = false
			lock.visible = false
			continue

		var info := Session.level_info(current_world, i)
		if info.is_empty():
			# Monde pas encore renseigné : on montre des emplacements verrouillés
			# pour que le monde 3 soit visible même sans niveaux finis/en base.
			button.visible = true
			button.disabled = true
			button.text = "Niveau %s" % str(i + 1)
			lock.visible = true
			button.modulate = Color.WHITE
			if has_style:
				card_styles[i].border_color = CARD_BORDER
				card_styles[i].bg_color = CARD_BG
			continue

		button.visible = true
		var open: bool = Session.is_level_unlocked(current_world, i)
		button.disabled = not can_control or not open
		var level_name = info.get("level_name", null)
		button.text = str(level_name) if level_name != null else ("Niveau %s" % str(i + 1))
		lock.visible = not open
		button.modulate = Color.WHITE

		# La carte choisie a une bordure dorée et un fond un peu plus clair.
		var selected: bool = i == current_level
		if has_style:
			card_styles[i].border_color = CARD_BORDER_SELECTED if selected else CARD_BORDER
			card_styles[i].bg_color = CARD_BG_SELECTED if selected else CARD_BG

	var current_info := Session.level_info(current_world, current_level)
	var can_launch: bool = not current_info.is_empty() \
		and Session.is_level_unlocked(current_world, current_level)
	launch.disabled = not can_control or not can_launch
	back.disabled = not can_control

	# Message d'aide adapté à la situation.
	var world_has_any_scene := false
	for i in range(LEVELS_PER_WORLD):
		var wi := Session.level_info(current_world, i)
		if not wi.is_empty() and Session.has_scene(str(wi.get("scene_code", ""))):
			world_has_any_scene = true
			break

	if not Session.has_world(current_world):
		hint.text = "Ce monde n'est pas encore disponible."
	elif current_info.is_empty():
		hint.text = "Ce niveau n'est pas encore disponible."
	elif not world_has_any_scene:
		hint.text = "Ce monde arrive bientôt."
	elif not Session.is_world_unlocked(current_world):
		hint.text = "Termine les niveaux du monde précédent."
	elif not Session.has_scene(str(current_info.get("scene_code", ""))):
		hint.text = "Ce niveau n'est pas encore disponible."
	elif not Session.is_level_unlocked(current_world, current_level):
		hint.text = "Termine le niveau précédent pour débloquer celui-ci."
	else:
		var best_raw = current_info.get("best_time_ms", 0)
		var best_ms := 0
		if typeof(best_raw) == TYPE_INT:
			best_ms = best_raw
		elif typeof(best_raw) == TYPE_FLOAT:
			best_ms = int(best_raw)
		elif typeof(best_raw) == TYPE_STRING and str(best_raw).is_valid_int():
			best_ms = int(str(best_raw))
		if best_ms > 0:
			hint.text = "Choisis un niveau de %s. Meilleur temps : %s." % [Session.world_name(current_world), _format_time_ms(best_ms)]
		else:
			hint.text = "Choisis un niveau de %s." % Session.world_name(current_world)


func _format_time_ms(time_ms: int) -> String:
	if time_ms <= 0:
		return "--"
	var total_s: float = float(time_ms) / 1000.0
	@warning_ignore("integer_division")
	var minutes: int = int(total_s) / 60
	var seconds := fmod(total_s, 60.0)
	if minutes > 0:
		return "%d:%05.2f" % [minutes, seconds]
	return "%.2f s" % seconds


# Premier monde présent en base.
func _first_world() -> int:
	for world in range(WORLD_TABS):
		if Session.has_world(world):
			return world
	return 0


# Affiche le fond complet du monde sélectionné (tous les calques/assets).
func _apply_world_background(world: int) -> void:
	if background_instance != null:
		background_instance.queue_free()
		background_instance = null

	var index := mini(world, WORLD_BACKGROUNDS.size() - 1)
	var packed: PackedScene = WORLD_BACKGROUNDS[index]
	if packed == null:
		return
	background_instance = packed.instantiate()
	background.add_child(background_instance)


# Étape 1 : écrire le choix dans Session. Étape 2 : ouvrir level.tscn.
# En réseau, le serveur mémorise le choix et prévient les deux clients.
func on_launch_pressed() -> void:
	if not Session.is_local_master():
		return
	var info := Session.level_info(current_world, current_level)
	if info.is_empty():
		return
	if not Session.is_level_unlocked(current_world, current_level):
		return

	var scene_code := str(info.get("scene_code", ""))
	if not Session.select_scene(scene_code):
		return

	if Session.has_network_peer():
		Session.request_start_game.rpc_id(1, scene_code)
	else:
		get_tree().change_scene_to_file(Session.GAME_SCENE)


# Bouton Retour : revient au menu d'attente (synchronisé en réseau).
func on_back_pressed() -> void:
	if not Session.is_local_master():
		return
	if Session.has_network_peer():
		Session.request_scene_change.rpc_id(1, Session.WAITING_SCENE)
	else:
		get_tree().change_scene_to_file(Session.WAITING_SCENE)
