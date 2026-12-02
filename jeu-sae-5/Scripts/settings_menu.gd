extends Control
# Écran des options : trois onglets comme la sélection de niveau.
# Écran / Audio / Commandes. La résolution et le plein écran sont fonctionnels,
# les volumes restent à brancher.

const MENU_SCENE := "res://Scenes/main_menu.tscn"

var current_tab: int = 0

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


func _ready() -> void:
	for i in tabs.size():
		var index: int = i  # Copie de i pour que chaque lambda garde son propre index.
		tabs[i].pressed.connect(func(): select_tab(index))

	# La case reflète l'état réel de la fenêtre au démarrage.
	fullscreen_check.button_pressed = (
		DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	)

	# Sélectionne la résolution courante si elle est dans la liste.
	var current_size := DisplayServer.window_get_size()
	for i in resolution_option.item_count:
		if resolution_option.get_item_metadata(i) == current_size:
			resolution_option.selected = i
			break

	refresh()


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
	DisplayServer.window_set_size(size)


func _on_fullscreen_toggled(pressed: bool) -> void:
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if pressed else DisplayServer.WINDOW_MODE_WINDOWED
	DisplayServer.window_set_mode(mode)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(MENU_SCENE)
