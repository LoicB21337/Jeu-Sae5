extends Control
# Écran des options : trois onglets comme la sélection de niveau.
# Écran / Audio / Commandes. La résolution et le plein écran sont fonctionnels,
# les volumes restent à brancher.

const MENU_SCENE := "res://Scenes/main_menu.tscn"
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
]
const UI_SCALES: Array[float] = [1.0, 1.5, 2.0]
# Préchargé pour ne pas dépendre du cache des classes globales du projet.
const GameSettingsScript := preload("res://Scripts/game_settings.gd")

var current_tab: int = 0
var settings: Resource

@onready var tabs: Array[Button] = [
	$Center/Panel/Main/TabsBar/Tabs/Screen,
	$Center/Panel/Main/TabsBar/Tabs/Audio,
	$Center/Panel/Main/TabsBar/Tabs/Controls,
]
@onready var sections: Array[Control] = [
	$Center/Panel/Main/Content/Screen,
	$Center/Panel/Main/Content/Audio,
	$Center/Panel/Main/Content/Controls,
]
@onready var resolution_option: OptionButton = $Center/Panel/Main/Content/Screen/ResolutionRow/Resolution
@onready var fullscreen_check: CheckButton = $Center/Panel/Main/Content/Screen/Fullscreen
@onready var ui_scale_option: OptionButton = $Center/Panel/Main/Content/Screen/UiScaleRow/UiScale
@onready var music_slider: HSlider = $Center/Panel/Main/Content/Audio/MusicRow/MusicVolume
@onready var sfx_slider: HSlider = $Center/Panel/Main/Content/Audio/SfxRow/SfxVolume


func _ready() -> void:
	settings = GameSettingsScript.load_from_disk()

	for i in tabs.size():
		var index: int = i  # Copie de i pour que chaque lambda garde son propre index.
		tabs[i].pressed.connect(func(): select_tab(index))

	# Remplit la liste des résolutions disponibles.
	for resolution in _build_resolutions():
		resolution_option.add_item("%d x %d" % [resolution.x, resolution.y])
		resolution_option.set_item_metadata(resolution_option.item_count - 1, resolution)

	# set_pressed_no_signal évite de déclencher le signal "toggled" :
	# sinon le mode (et donc la taille) de la fenêtre change dès l'ouverture du menu.
	fullscreen_check.set_pressed_no_signal(
		DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	)

	# Sélectionne la résolution interne courante si elle est dans la liste.
	var current_size := get_window().content_scale_size
	for i in resolution_option.item_count:
		if resolution_option.get_item_metadata(i) == current_size:
			resolution_option.select(i)
			break

	# Remplit la liste des échelles d'interface et sélectionne celle en cours.
	for factor in UI_SCALES:
		ui_scale_option.add_item("%d %%" % roundi(factor * 100.0))
		ui_scale_option.set_item_metadata(ui_scale_option.item_count - 1, factor)

	var current_factor := get_window().content_scale_factor
	var selected_scale := 0
	for i in ui_scale_option.item_count:
		if is_equal_approx(ui_scale_option.get_item_metadata(i), current_factor):
			selected_scale = i
			break
	ui_scale_option.select(selected_scale)

	# Les volumes sont restaurés avant de brancher les signaux : le simple
	# affichage des valeurs sauvegardées ne doit pas relancer un enregistrement.
	music_slider.value = settings.music_volume
	sfx_slider.value = settings.sfx_volume
	music_slider.value_changed.connect(_on_music_volume_changed)
	sfx_slider.value_changed.connect(_on_sfx_volume_changed)

	refresh()


# Liste hybride : quelques résolutions courantes + celle de l'écran détecté
# + la résolution interne actuelle, sans doublons et triées par taille.
func _build_resolutions() -> Array[Vector2i]:
	var sizes: Array[Vector2i] = RESOLUTIONS.duplicate()

	var screen_size := DisplayServer.screen_get_size()
	if screen_size.x > 0 and screen_size.y > 0:
		sizes.append(screen_size)

	var current_size: Vector2i = get_window().content_scale_size
	if current_size.x > 0 and current_size.y > 0:
		sizes.append(current_size)

	var unique_sizes: Array[Vector2i] = []
	for size in sizes:
		if not unique_sizes.has(size):
			unique_sizes.append(size)

	unique_sizes.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool:
			if a.x * a.y == b.x * b.y:
				return a.x < b.x
			return a.x * a.y < b.x * b.y
	)
	return unique_sizes


func select_tab(index: int) -> void:
	current_tab = index
	refresh()


# Onglet actif en blanc, les autres grisés ; une seule section affichée à la fois.
func refresh() -> void:
	for i in tabs.size():
		tabs[i].modulate = Color.WHITE if i == current_tab else Color(0.6, 0.6, 0.6)
		sections[i].visible = (i == current_tab)


func _on_resolution_selected(index: int) -> void:
	var size: Vector2i = resolution_option.get_item_metadata(index)
	# Modifie seulement la résolution interne du jeu (le rendu est mis à
	# l'échelle) : la fenêtre garde sa taille actuelle.
	get_window().content_scale_size = size
	_save_settings()


func _on_ui_scale_selected(index: int) -> void:
	var factor: float = ui_scale_option.get_item_metadata(index)
	get_window().content_scale_factor = factor
	_save_settings()


func _on_fullscreen_toggled(pressed: bool) -> void:
	# Le jeu démarre en fenêtre maximisée : désactiver le plein écran doit
	# revenir à cet état, pas à une petite fenêtre.
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if pressed else DisplayServer.WINDOW_MODE_MAXIMIZED
	DisplayServer.window_set_mode(mode)
	_save_settings()


func _on_music_volume_changed(value: float) -> void:
	settings.music_volume = value
	settings.save_to_disk()


func _on_sfx_volume_changed(value: float) -> void:
	settings.sfx_volume = value
	settings.save_to_disk()


# Relit l'état courant de la fenêtre et l'écrit sur disque. Les réglages qui
# ne sont pas modifiés ici (volumes) sont conservés tels quels.
func _save_settings() -> void:
	settings.resolution = get_window().content_scale_size
	settings.ui_scale = get_window().content_scale_factor
	settings.fullscreen = fullscreen_check.button_pressed
	settings.save_to_disk()


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(MENU_SCENE)
