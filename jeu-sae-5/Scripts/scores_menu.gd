extends Control
# Ecran des scores : affiche le meilleur resultat par niveau (par equipe de 2 joueurs)
# et le classement detaille du niveau selectionne.

# Onglets de monde dans la barre du haut.
@onready var world_buttons: Array[Button] = [
	$Main/WorldBar/WorldTabs/World1,
	$Main/WorldBar/WorldTabs/World2,
	$Main/WorldBar/WorldTabs/World3,
]

# Lignes du tableau (une par niveau), definies dans la scene.
@onready var rows: Array[Button] = [
	$Main/Content/BoardPanel/BoardVBox/Rows/Row1,
	$Main/Content/BoardPanel/BoardVBox/Rows/Row2,
	$Main/Content/BoardPanel/BoardVBox/Rows/Row3,
	$Main/Content/BoardPanel/BoardVBox/Rows/Row4,
]

# Panneau de detail (classement du niveau selectionne).
@onready var detail_title: Label = $Main/Content/DetailPanel/DetailVBox/DetailTitle
@onready var detail_list: VBoxContainer = $Main/Content/DetailPanel/DetailVBox/DetailList

# Bouton de retour et message d'aide en bas.
@onready var back_button: Button = $Main/Bottom/Back
@onready var bottom_hint: Label = $Main/Bottom/Hint

# Monde actuellement affiche (0 = Monde 1).
var current_world: int = 0

# Niveau selectionne pour le panneau de detail (0 = Niveau 1).
var selected_level: int = 0

const LEVELS_PER_WORLD := 4
const WORLD_NAMES := ["Monde 1", "Monde 2", "Monde 3"]

# Couleurs des lignes (meme palette que la selection de niveaux).
const ROW_NORMAL := Color(0.06, 0.07, 0.12, 0.8)
const ROW_SELECTED := Color(0.14, 0.16, 0.26, 0.92)
const BORDER_NORMAL := Color(0.78, 0.74, 0.62, 0.45)
const BORDER_SELECTED := Color(1, 0.92, 0.65, 1)


# Branche les boutons et affiche l'etat initial.
func _ready() -> void:
	for i in range(world_buttons.size()):
		world_buttons[i].pressed.connect(_on_world_pressed.bind(i))
	for i in range(rows.size()):
		rows[i].pressed.connect(_on_level_selected.bind(i))
	back_button.pressed.connect(_on_back_pressed)
	_refresh()
	back_button.grab_focus.call_deferred()


# Change le monde affiche et revient au niveau 1.
func _on_world_pressed(world: int) -> void:
	current_world = world
	selected_level = 0
	_refresh()


# Retour au menu principal.
func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


# Met a jour le tableau et le panneau de detail pour le monde courant.
func _refresh() -> void:
	for i in range(world_buttons.size()):
		world_buttons[i].modulate = Color.WHITE if i == current_world else Color(0.6, 0.6, 0.6)

	var best_by_level: Array = ScoresService.get_best_by_level(current_world)
	for level in range(LEVELS_PER_WORLD):
		var entry = best_by_level[level]
		_apply_row_style(rows[level], level == selected_level)

		var has_result := entry != null
		var team_text := ScoresService.team_name(entry) if has_result else "--"
		var time_text := ScoresService.format_time(float(entry["time_s"])) if has_result else "--"
		var score_text := str(entry["score"]) if has_result else "--"
		var dim := Color(0.92, 0.9, 0.84, 1) if has_result else Color(0.62, 0.6, 0.56, 1)
		_set_row(rows[level], str(level + 1), team_text, time_text, score_text, dim)

	bottom_hint.text = "Les scores sont par equipe (Joueur 1 & Joueur 2). Monde : %s." % WORLD_NAMES[current_world]
	_refresh_detail()


# Met a jour les textes/couleurs d'une ligne.
func _set_row(row: Button, level: String, team: String, time: String, score: String, dim: Color) -> void:
	row.get_node("HBox/Level").text = level
	for pair in [["HBox/Team", team], ["HBox/Time", time], ["HBox/Score", score]]:
		var label: Label = row.get_node(pair[0])
		label.text = pair[1]
		label.add_theme_color_override("font_color", dim)


# Applique le style d'une ligne selon qu'elle est selectionnee ou non.
func _apply_row_style(row: Button, selected: bool) -> void:
	var normal := _row_style(ROW_SELECTED if selected else ROW_NORMAL, BORDER_SELECTED if selected else BORDER_NORMAL)
	var hover := _row_style(Color(0.1, 0.12, 0.2, 0.9), Color(0.95, 0.85, 0.55, 0.9))
	var pressed := _row_style(Color(0.14, 0.16, 0.26, 0.95), Color(1, 0.92, 0.65, 1))
	row.add_theme_stylebox_override("normal", normal)
	row.add_theme_stylebox_override("hover", hover)
	row.add_theme_stylebox_override("pressed", pressed)
	row.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


# Cree un style de ligne (couleurs de fond/bordure).
func _row_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.corner_radius_top_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_right = 10
	style.corner_radius_bottom_left = 10
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


# Selectionne un niveau et met a jour l'affichage.
func _on_level_selected(level: int) -> void:
	selected_level = level
	_refresh()


# Affiche le classement de toutes les equipes pour le niveau selectionne.
func _refresh_detail() -> void:
	for child in detail_list.get_children():
		child.queue_free()

	detail_title.text = "CLASSEMENT - %s NIVEAU %d" % [WORLD_NAMES[current_world].to_upper(), selected_level + 1]
	var board: Array[Dictionary] = ScoresService.get_leaderboard(current_world, selected_level)
	if board.is_empty():
		detail_list.add_child(_detail_label("Aucun resultat pour ce niveau.", Color(0.75, 0.73, 0.68, 1)))
		return

	# Affiche chaque equipe (une paire joueur 1 / joueur 2) dans l'ordre du classement.
	for i in range(board.size()):
		var entry: Dictionary = board[i]
		var text := "#%d  %s  -  %s  -  %d pts" % [
			i + 1,
			ScoresService.team_name(entry),
			ScoresService.format_time(float(entry["time_s"])),
			int(entry["score"]),
		]
		detail_list.add_child(_detail_label(text, Color(0.92, 0.9, 0.84, 1)))


# Cree un label pour une ligne du classement detaille.
func _detail_label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", color)
	return label
