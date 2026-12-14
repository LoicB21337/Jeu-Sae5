extends Control
# Ecran des scores : sélection d'un monde puis d'un niveau, et affichage du
# classement du niveau (meilleur temps en premier) depuis l'API.

@onready var world_buttons: Array[Button] = [
	$Main/WorldBar/WorldTabs/World1,
	$Main/WorldBar/WorldTabs/World2,
	$Main/WorldBar/WorldTabs/World3,
]

@onready var level_buttons: Array[Button] = [
	$Main/Content/BoardPanel/BoardVBox/LevelBar/Level1,
	$Main/Content/BoardPanel/BoardVBox/LevelBar/Level2,
	$Main/Content/BoardPanel/BoardVBox/LevelBar/Level3,
]

@onready var ranking_list: VBoxContainer = $Main/Content/BoardPanel/BoardVBox/RankingScroll/RankingList
@onready var board_title: Label = $Main/Content/BoardPanel/BoardVBox/BoardTitle
@onready var back_button: Button = $Main/Bottom/Back
@onready var bottom_hint: Label = $Main/Bottom/Hint

var current_world: int = 0
var selected_level: int = 0

const LEVELS_PER_WORLD := 3

const ROW_NORMAL := Color(0.06, 0.07, 0.12, 0.8)
const ROW_ALT := Color(0.09, 0.11, 0.18, 0.85)
const BORDER := Color(0.78, 0.74, 0.62, 0.35)

# Cache des classements par scene_code.
var _cache: Dictionary = {}
var _pending: Dictionary = {}


func _ready() -> void:
	_apply_focus_style()
	for i in range(world_buttons.size()):
		world_buttons[i].pressed.connect(_on_world_pressed.bind(i))
	for i in range(level_buttons.size()):
		level_buttons[i].pressed.connect(_on_level_selected.bind(i))
	back_button.pressed.connect(_on_back_pressed)
	_refresh()
	_fetch_ranking(_scene_code_for(current_world, selected_level))
	back_button.grab_focus.call_deferred()


# Rend le focus clavier/manette visible (le thème utilise un StyleBoxEmpty).
func _apply_focus_style() -> void:
	var focus_style := StyleBoxFlat.new()
	focus_style.bg_color = Color(1.0, 0.86, 0.4, 0.12)
	focus_style.border_color = Color(1.0, 0.9, 0.55, 1.0)
	focus_style.set_border_width_all(3)
	focus_style.set_corner_radius_all(8)
	focus_style.set_expand_margin_all(1.0)
	for node in find_children("*", "Control", true, false):
		if node is Button or node is LineEdit:
			(node as Control).add_theme_stylebox_override("focus", focus_style)


func _on_world_pressed(world: int) -> void:
	current_world = world
	selected_level = 0
	_refresh()
	_fetch_ranking(_scene_code_for(current_world, selected_level))


func _on_level_selected(level: int) -> void:
	selected_level = level
	_refresh()
	_fetch_ranking(_scene_code_for(current_world, selected_level))


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


func _refresh() -> void:
	for i in range(world_buttons.size()):
		world_buttons[i].visible = true
		world_buttons[i].text = Session.world_name(i)
		world_buttons[i].modulate = Color.WHITE if i == current_world else Color(0.6, 0.6, 0.6)

	var world_level_count := Session.world_levels(current_world).size()
	for i in range(level_buttons.size()):
		var btn := level_buttons[i]
		var info := Session.level_info(current_world, i)
		if info.is_empty():
			btn.visible = true
			btn.text = "Niveau %d" % (i + 1)
			btn.disabled = true
			btn.modulate = Color(0.65, 0.65, 0.65)
			continue
		btn.visible = true
		btn.text = str(info.get("level_name", "Niveau %d" % (i + 1)))
		btn.disabled = _scene_code_for(current_world, i).is_empty()
		btn.modulate = Color.WHITE if i == selected_level else Color(0.65, 0.65, 0.65)
	if selected_level >= world_level_count and world_level_count > 0:
		selected_level = 0

	var wname := Session.world_name(current_world)
	board_title.text = "CLASSEMENT - %s / NIVEAU %d" % [wname.to_upper(), selected_level + 1]
	if not Session.has_world(current_world):
		bottom_hint.text = "Ce monde n'est pas encore disponible."
	else:
		bottom_hint.text = "Classement par meilleur temps (équipe Joueur 1 & Joueur 2). %s." % wname
	_refresh_ranking()


func _refresh_ranking() -> void:
	for child in ranking_list.get_children():
		child.queue_free()

	var scene_code := _scene_code_for(current_world, selected_level)
	if scene_code.is_empty():
		ranking_list.add_child(_message_label("Niveau indisponible."))
		return
	if _pending.get(scene_code, false) and not _cache.has(scene_code):
		ranking_list.add_child(_message_label("Chargement du classement..."))
		return

	var board: Array = _cache.get(scene_code, [])
	if board.is_empty():
		ranking_list.add_child(_message_label("Aucun temps enregistré pour ce niveau."))
		return

	for i in range(board.size()):
		var entry: Dictionary = board[i]
		ranking_list.add_child(_row(i, entry))


func _row(index: int, entry: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _row_style(ROW_ALT if index % 2 == 1 else ROW_NORMAL))

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	panel.add_child(h)

	h.add_child(_cell(str(int(entry.get("ranking", index + 1))), 90, true))
	h.add_child(_cell(_team_name(entry), 0, false, true))
	h.add_child(_cell(_format_time_ms(int(entry.get("best_time_ms", 0))), 160, true))
	h.add_child(_cell(str(int(entry.get("completion_count", 0))), 100, true))
	return panel


func _cell(text: String, min_width: int, center: bool, expand: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if center else HORIZONTAL_ALIGNMENT_LEFT
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(0.92, 0.9, 0.84, 1))
	if min_width > 0:
		label.custom_minimum_size = Vector2(min_width, 0)
	if expand:
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _row_style(bg: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = BORDER
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_right = 8
	style.corner_radius_bottom_left = 8
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


func _message_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(0.75, 0.73, 0.68, 1))
	return label


func _scene_code_for(world: int, level: int) -> String:
	var info := Session.level_info(world, level)
	return str(info.get("scene_code", ""))


func _team_name(entry: Dictionary) -> String:
	return "%s & %s" % [str(entry.get("first_player_nickname", "?")), str(entry.get("second_player_nickname", "?"))]


func _format_time_ms(time_ms: int) -> String:
	if time_ms <= 0:
		return "--"
	var total_s: float = float(time_ms) / 1000.0
	var minutes := int(total_s) / 60
	var seconds := fmod(total_s, 60.0)
	if minutes > 0:
		return "%d:%05.2f" % [minutes, seconds]
	return "%.2f s" % total_s


func _fetch_ranking(scene_code: String) -> void:
	if scene_code.is_empty() or _pending.get(scene_code, false):
		return
	if _cache.has(scene_code):
		_refresh()
		return
	_pending[scene_code] = true
	var http := HTTPRequest.new()
	http.set_tls_options(Session.tls_options())
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(_on_ranking_fetched.bind(http, scene_code))
	var url := "%s/rankings?scene_code=%s" % [Session.LOBBY_URL, scene_code.uri_encode()]
	var err := http.request(url, [], HTTPClient.METHOD_GET)
	if err != OK:
		_pending[scene_code] = false
		http.queue_free()


func _on_ranking_fetched(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest, scene_code: String) -> void:
	http.queue_free()
	_pending[scene_code] = false
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_refresh()
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		_refresh()
		return
	var rankings = data.get("rankings", [])
	if typeof(rankings) == TYPE_ARRAY:
		_cache[scene_code] = rankings
	_refresh()
