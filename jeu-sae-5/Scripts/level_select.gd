extends Control
# Écran de sélection : il ne charge aucun niveau, il choisit juste un index
# et le confie à Session avant d'ouvrir level.tscn.

# Noms des mondes affichés dans le message d'aide du bas.
const WORLD_NAMES := ["Monde 1", "Monde 2", "Monde 3"]

# Fond affiché derrière la grille selon le monde sélectionné.
const WORLD_BACKGROUNDS := [
	preload("res://Assets/background_world1.png"),
	preload("res://Assets/background_world2.png"),
	preload("res://Assets/bg1/bg1montagnes.png"),
]

# Onglet actuellement actif dans la barre du haut (0 à 2).
var current_world: int = 0

# Case actuellement sélectionnée dans la grille (0 à 5).
var current_level: int = 0

# Couleurs des boîtes de niveaux (identiques au panneau des options).
const CARD_BG := Color(0.06, 0.07, 0.12, 0.8)
const CARD_BG_SELECTED := Color(0.14, 0.16, 0.26, 0.92)
const CARD_BORDER := Color(0.78, 0.74, 0.62, 0.45)
const CARD_BORDER_SELECTED := Color(1, 0.92, 0.65, 1)

# Fond affiché derrière la grille.
@onready var background: TextureRect = $Background

# Les trois boutons de la barre des mondes.
@onready var world1: Button = $Main/WorldBar/WorldTabs/World1
@onready var world2: Button = $Main/WorldBar/WorldTabs/World2
@onready var world3: Button = $Main/WorldBar/WorldTabs/World3

# Petits cadenas affichés sur les mondes encore verrouillés.
@onready var world2_lock: TextureRect = $Main/WorldBar/WorldTabs/World2/Lock
@onready var world3_lock: TextureRect = $Main/WorldBar/WorldTabs/World3/Lock

# Les 6 cartes de la grille, dans l'ordre (ligne 1 puis ligne 2).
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
var card_styles: Array[StyleBoxFlat] = []

# Message d'aide en bas de l'écran (verrous, instruction...).
@onready var hint: Label = $Main/Bottom/Hint

# Bouton qui lance la partie : c'est lui qui ouvre level.tscn.
@onready var launch: Button = $Main/Bottom/Launch

# Bouton de retour vers le menu d'attente.
@onready var back: Button = $Main/Bottom/Back


# Branche les clics et applique l'affichage initial quand l'écran démarre.
func _ready() -> void:
	# Cliquer un onglet change de monde et revient au niveau 1.
	world1.pressed.connect(func(): select_world(0))
	world2.pressed.connect(func(): select_world(1))
	world3.pressed.connect(func(): select_world(2))

	for i in level_buttons.size():
		var index: int = i  # Copie de i : sinon les 6 lambdas partageraient la dernière valeur.
		level_buttons[i].pressed.connect(func(): select_level(index))

		# Chaque carte reçoit sa propre copie du style pour pouvoir la surligner.
		var style := level_buttons[i].get_theme_stylebox("normal").duplicate() as StyleBoxFlat
		level_buttons[i].add_theme_stylebox_override("normal", style)
		card_styles.append(style)

	launch.pressed.connect(on_launch_pressed)
	back.pressed.connect(on_back_pressed)

	refresh()


# Change de monde (0 à 2) et sélectionne le premier niveau par défaut.
# Seul le joueur 1 (maître) peut modifier la sélection.
func select_world(world: int) -> void:
	if not Session.is_local_master():
		return
	current_world = world
	current_level = 0
	refresh()


# Sélectionne une case de la grille (0 à 5) et la fait apparaître en blanc.
# Note : cliquer une carte ne lance pas le jeu, il faut ensuite cliquer Lancer.
func select_level(level: int) -> void:
	if not Session.is_local_master():
		return
	current_level = level
	refresh()


# Redessine tout l'écran : verrous, couleurs, textes et bouton Lancer.
func refresh() -> void:
	# Seul le joueur 1 peut manipuler le sélecteur ; le joueur 2 voit les
	# cartes mais tous ses boutons restent désactivés.
	var can_control: bool = Session.is_local_master()
	background.texture = WORLD_BACKGROUNDS[current_world]

	var world2_open: bool = Session.is_world_unlocked(1)  # Demande la règle à Session.
	world2.disabled = not can_control or not world2_open
	world2_lock.visible = not world2_open

	var world3_open: bool = Session.is_world_unlocked(2)  # Demande la règle à Session.
	world3.disabled = not can_control or not world3_open
	world3_lock.visible = not world3_open

	world1.disabled = not can_control

	# L'onglet actif est blanc, l'autre est grisé.
	world1.modulate = Color.WHITE if current_world == 0 else Color(0.6, 0.6, 0.6)
	world2.modulate = Color.WHITE if current_world == 1 else Color(0.6, 0.6, 0.6)
	world3.modulate = Color.WHITE if current_world == 2 else Color(0.6, 0.6, 0.6)

	for i in level_buttons.size():
		# Une case n'est jouable que si sa paire de scènes existe ET qu'elle
		# est débloquée. Les niveaux 4-6 restent donc verrouillés pour l'instant.
		var open: bool = _level_exists(i) and Session.is_level_unlocked(current_world, i)
		var button: Button = level_buttons[i]  # La carte en cours de mise à jour.

		button.disabled = not can_control or not open
		button.text = "Niveau %d" % (i + 1)
		level_locks[i].visible = not open
		button.modulate = Color.WHITE

		# La carte choisie a une bordure dorée et un fond un peu plus clair.
		var selected: bool = i == current_level
		card_styles[i].border_color = CARD_BORDER_SELECTED if selected else CARD_BORDER
		card_styles[i].bg_color = CARD_BG_SELECTED if selected else CARD_BG

	var can_launch: bool = _level_exists(current_level) \
		and Session.is_level_unlocked(current_world, current_level)
	launch.disabled = not can_control or not can_launch
	back.disabled = not can_control

	# Message d'aide adapté à la situation.
	if not Session.is_world_unlocked(current_world):
		hint.text = "Termine tous les niveaux du monde précédent."
	elif not _level_exists(current_level):
		hint.text = "Ce niveau n'est pas encore disponible."
	elif not Session.is_level_unlocked(current_world, current_level):
		hint.text = "Termine le niveau précédent pour débloquer celui-ci."
	else:
		hint.text = "Choisis un niveau de %s." % WORLD_NAMES[current_world]


# Vérifie qu'une paire de scènes existe bien pour cet index de niveau.
func _level_exists(level: int) -> bool:
	return level >= 0 and level < Level.LEVELS.size()


# Étape 1 : écrire le choix dans Session. Étape 2 : ouvrir level.tscn.
# En réseau, le serveur mémorise le choix et prévient les deux clients.
func on_launch_pressed() -> void:
	if not Session.is_local_master():
		return
	if not _level_exists(current_level):
		return
	if not Session.is_level_unlocked(current_world, current_level):
		return

	Session.selected_world = current_world
	Session.selected_level = current_level

	if Session.has_network_peer():
		Session.request_start_game.rpc_id(1, current_world, current_level)
	else:
		get_tree().change_scene_to_file("res://Scenes/level.tscn")


# Bouton Retour : revient au menu d'attente (synchronisé en réseau).
func on_back_pressed() -> void:
	if not Session.is_local_master():
		return
	if Session.has_network_peer():
		Session.request_scene_change.rpc_id(1, "res://Scenes/waiting_menu.tscn")
	else:
		get_tree().change_scene_to_file("res://Scenes/waiting_menu.tscn")
