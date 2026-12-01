extends Control
# Écran des options (frontend pour l'instant).
# Trois onglets comme la sélection de niveau : Écran / Audio / Commandes.
# Les contrôles sont visibles mais ne sont pas encore branchés sur le jeu.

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


func _ready() -> void:
	for i in tabs.size():
		var index: int = i  # Copie de i pour que chaque lambda garde son propre index.
		tabs[i].pressed.connect(func(): select_tab(index))
	refresh()


func select_tab(index: int) -> void:
	current_tab = index
	refresh()


# Onglet actif en blanc, les autres grisés ; une seule section affichée à la fois.
func refresh() -> void:
	for i in tabs.size():
		tabs[i].modulate = Color.WHITE if i == current_tab else Color(0.6, 0.6, 0.6)
		sections[i].visible = (i == current_tab)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(MENU_SCENE)
