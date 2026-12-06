extends Control

@onready var world_buttons: Array[Button] = [
	$Main/WorldBar/WorldTabs/World1,
	$Main/WorldBar/WorldTabs/World2,
	$Main/WorldBar/WorldTabs/World3,
]
@onready var rows_box: VBoxContainer = $Main/Content/BoardPanel/BoardVBox/Rows
@onready var detail_title: Label = $Main/Content/DetailPanel/DetailVBox/DetailTitle
@onready var detail_hint: Label = $Main/Content/DetailPanel/DetailVBox/DetailHint
@onready var detail_list: VBoxContainer = $Main/Content/DetailPanel/DetailVBox/DetailList
@onready var back_button: Button = $Main/Bottom/Back
@onready var bottom_hint: Label = $Main/Bottom/Hint

var current_world: int = 0
var selected_level: int = 0

const LEVELS_PER_WORLD := 4
const WORLD_NAMES := ["Monde 1", "Monde 2", "Monde 3"]

const ROW_NORMAL := Color(0.06, 0.07, 0.12, 0.8)
const ROW_SELECTED := Color(0.14, 0.16, 0.26, 0.92)
const BORDER_NORMAL := Color(0.78, 0.74, 0.62, 0.45)
const BORDER_SELECTED := Color(1, 0.92, 0.65, 1)

var row_styles: Array[StyleBoxFlat] = []


func _ready() -> void:
	for i in range(world_buttons.size()):
		world_buttons[i].pressed.connect(_on_world_pressed.bind(i))
	back_button.pressed.connect(_on_back_pressed)
	_refresh()
	back_button.grab_focus.call_deferred()


func _on_world_pressed(world: int) -> void:
	current_world = world
	selected_level = 0
	_refresh()


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


func _refresh() -> void:
	for i in range(world_buttons.size()):
		world_buttons[i].modulate = Color.WHITE if i == current_world else Color(0.6, 0.6, 0.6)

	for child in rows_box.get_children():
		child.queue_free()
	row_styles.clear()

	var best_by_level: Array = ScoresService.get_best_by_level(current_world)
	for level in range(LEVELS_PER_WORLD):
		var entry = best_by_level[level]
		var row := Button.new()
		row.custom_minimum_size = Vector2(0, 52)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.focus_mode = Control.FOCUS_ALL

		var style := StyleBoxFlat.new()
		style.bg_color = ROW_SELECTED if level == selected_level else ROW_NORMAL
		style.border_color = BORDER_SELECTED if level == selected_level else BORDER_NORMAL
		_set_style_borders(style, 2)
		_set_style_radius(style, 10)
		style.content_margin_left = 10
		style.content_margin_right = 10
		style.content_margin_top = 8
		style.content_margin_bottom = 8

		var hover_style := style.duplicate() as StyleBoxFlat
		hover_style.bg_color = Color(0.1, 0.12, 0.2, 0.9)
		hover_style.border_color = Color(0.95, 0.85, 0.55, 0.9)
		var pressed_style := style.duplicate() as StyleBoxFlat
		pressed_style.bg_color = Color(0.14, 0.16, 0.26, 0.95)
		pressed_style.border_color = Color(1, 0.92, 0.65, 1)

		row.add_theme_stylebox_override("normal", style)
		row.add_theme_stylebox_override("hover", hover_style)
		row.add_theme_stylebox_override("pressed", pressed_style)
		row.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		row_styles.append(style)

		var h := HBoxContainer.new()
		h.set_anchors_preset(Control.PRESET_FULL_RECT)
		h.offset_left = 10
		h.offset_top = 6
		h.offset_right = -10
		h.offset_bottom = -6
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_theme_constant_override("separation", 8)
		row.add_child(h)

		h.add_child(_make_cell(str(level + 1), 90, HORIZONTAL_ALIGNMENT_CENTER, Color(0.92, 0.9, 0.84, 1)))

		var team_text := "--"
		var time_text := "--:--"
		var score_text := "--"
		var dim := Color(0.62, 0.6, 0.56, 1)
		if entry != null:
			team_text = ScoresService.team_name(entry)
			time_text = ScoresService.format_time(entry["time_ms"])
			score_text = str(entry["score"])
			dim = Color(0.92, 0.9, 0.84, 1)

		h.add_child(_make_cell(team_text, 0, HORIZONTAL_ALIGNMENT_CENTER, dim, true))
		h.add_child(_make_cell(time_text, 120, HORIZONTAL_ALIGNMENT_CENTER, dim))
		h.add_child(_make_cell(score_text, 100, HORIZONTAL_ALIGNMENT_CENTER, dim))

		row.pressed.connect(_on_level_selected.bind(level))
		rows_box.add_child(row)

	bottom_hint.text = "Les scores sont par equipe (Joueur 1 & Joueur 2). Monde : %s." % WORLD_NAMES[current_world]
	_refresh_detail()


func _make_cell(text: String, min_width: int, align: HorizontalAlignment, color: Color, expand: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = align
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size = Vector2(min_width, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand else Control.SIZE_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", color)
	return label


func _set_style_borders(style: StyleBoxFlat, width: int) -> void:
	style.border_width_left = width
	style.border_width_top = width
	style.border_width_right = width
	style.border_width_bottom = width


func _set_style_radius(style: StyleBoxFlat, radius: int) -> void:
	style.corner_radius_top_left = radius
	style.corner_radius_top_right = radius
	style.corner_radius_bottom_right = radius
	style.corner_radius_bottom_left = radius


func _on_level_selected(level: int) -> void:
	selected_level = level
	_refresh()


func _refresh_detail() -> void:
	for child in detail_list.get_children():
		child.queue_free()

	detail_title.text = "CLASSEMENT - %s NIVEAU %d" % [WORLD_NAMES[current_world].to_upper(), selected_level + 1]
	detail_hint.text = "Toutes les equipes pour ce niveau (une equipe = 2 joueurs)."

	var board: Array[Dictionary] = ScoresService.get_leaderboard(current_world, selected_level)
	if board.is_empty():
		var empty := Label.new()
		empty.text = "Aucun resultat pour ce niveau."
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.add_theme_font_size_override("font_size", 13)
		empty.add_theme_color_override("font_color", Color(0.75, 0.73, 0.68, 1))
		detail_list.add_child(empty)
		return

	for i in range(board.size()):
		var entry: Dictionary = board[i]
		var panel := PanelContainer.new()
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.05, 0.06, 0.1, 0.75)
		style.border_color = Color(0.78, 0.74, 0.62, 0.25)
		_set_style_borders(style, 1)
		_set_style_radius(style, 8)
		style.content_margin_left = 10
		style.content_margin_right = 10
		style.content_margin_top = 8
		style.content_margin_bottom = 8
		panel.add_theme_stylebox_override("panel", style)

		var row := Label.new()
		row.text = "#%d  %s  -  %s  -  %d pts" % [
			i + 1,
			ScoresService.team_name(entry),
			ScoresService.format_time(entry["time_ms"]),
			entry["score"],
		]
		row.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_theme_font_size_override("font_size", 12)
		row.add_theme_color_override("font_color", Color(0.92, 0.9, 0.84, 1))
		panel.add_child(row)
		detail_list.add_child(panel)
