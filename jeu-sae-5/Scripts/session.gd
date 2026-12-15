extends Node

# Adresse de l'orchestrateur (lobby) qui crée les salles et donne leur adresse.
#const LOBBY_URL := "http://10.97.0.28:3000" # A utiliser pour le local (Multipass, sans HTTPS)
# VM jeu de l'université, en HTTPS (Caddy, port 443), par son nom DuckDNS
# (two-the-past.duckdns.org -> 10.1.136.64, certificat Let's Encrypt).
const LOBBY_URL := "https://two-the-past.duckdns.org"
# Ancienne adresse, avec notre propre autorité « Two the Past CA » :
#const LOBBY_URL := "https://10.1.136.64"

# Certificat de notre autorité « Two the Past CA » (tls-out/ca.crt de make-ca.sh).
# Utilisé seulement si USE_OWN_CA est vrai (ancienne adresse par IP).
const CA_CERT_PATH := "res://certs/ca.crt"
# false : certificat Let's Encrypt (DuckDNS), reconnu par Godot sans rien ajouter.
# true  : notre propre autorité, pour revenir à l'adresse https://10.1.136.64.
const USE_OWN_CA := false

const GameSettingsScript := preload("res://Scripts/game_settings.gd")
const SESSION_PATH := "user://session.cfg"

var room_code: String
var player_name: String = ""
var player_id: int = 0
var last_error: String = ""

# Options TLS du lobby, préparées une seule fois.
var _tls: TLSOptions = null


# Adresse WebSocket du serveur de jeu d'une salle.
# - Lobby en HTTPS (VMs de l'université) : wss://<nom du lobby>/salle/<port>,
#   relayé par Caddy vers le serveur Godot de la salle (seul le port 443 est ouvert).
# - Lobby en HTTP (Multipass en local) : ws://<hôte>:<port>, directement.
func game_server_url(host: String, port: int) -> String:
	if LOBBY_URL.begins_with("https://"):
		var lobby_host := LOBBY_URL.trim_prefix("https://").trim_suffix("/")
		return "wss://%s/salle/%d" % [lobby_host, port]
	return "ws://%s:%d" % [host, port]


# Options TLS pour toutes les requêtes vers le lobby.
# Let's Encrypt : les autorités connues de Godot suffisent.
# Notre autorité : n'accepte que les certificats signés par « Two the Past CA ».
# À appliquer sur chaque HTTPRequest : http.set_tls_options(Session.tls_options())
func tls_options() -> TLSOptions:
	if _tls == null and not USE_OWN_CA:
		_tls = TLSOptions.client()
	if _tls == null:
		var ca := X509Certificate.new()
		if ca.load(CA_CERT_PATH) == OK:
			_tls = TLSOptions.client(ca)
		else:
			push_error("Certificat %s introuvable : connexion HTTPS au lobby impossible." % CA_CERT_PATH)
			_tls = TLSOptions.client()
	return _tls


func is_logged_in() -> bool:
	return player_id > 0


func save_session() -> void:
	var config := ConfigFile.new()
	config.set_value("player", "id", player_id)
	config.set_value("player", "name", player_name)
	var error := config.save(SESSION_PATH)
	if error != OK:
		push_warning("Impossible d'enregistrer la session : %s." % error_string(error))


func clear_session() -> void:
	player_id = 0
	player_name = ""
	save_session()


func _load_session() -> void:
	var config := ConfigFile.new()
	if config.load(SESSION_PATH) != OK:
		return

	var saved_id := int(config.get_value("player", "id", 0))
	var saved_name := str(config.get_value("player", "name", ""))
	if saved_id > 0 and not saved_name.is_empty():
		player_id = saved_id
		player_name = saved_name


func _on_connected_to_server() -> void:
	if is_logged_in():
		register_identity.rpc_id(1, player_id, player_name)

func _ready() -> void:
	_load_session()
	multiplayer.connected_to_server.connect(_on_connected_to_server)

	var window := get_window()
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT

	var settings := GameSettingsScript.load_from_disk()
	if settings.resolution.x > 0 and settings.resolution.y > 0:
		window.content_scale_size = settings.resolution
	window.content_scale_factor = settings.ui_scale

	if settings.fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


const WAITING_SCENE := "res://Scenes/waiting_menu.tscn"
const SELECTION_SCENE := "res://Scenes/level_select.tscn"
const GAME_SCENE := "res://Scenes/level.tscn"
const MENU_SCENE := "res://Scenes/main_menu.tscn"

var player_slot: int = 0


func has_network_peer() -> bool:
	return multiplayer.has_multiplayer_peer() \
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)


func is_local_master() -> bool:
	if not has_network_peer():
		return true
	return master_id != 0 and master_id == multiplayer.get_unique_id()


# --- État de la salle -------------------------------------------------------

signal lobby_state_changed(player1_connected: bool, player2_connected: bool, local_is_master: bool, swapped: bool)

var player1_id: int = 0
var player2_id: int = 0
var master_id: int = 0
var layout_swapped: bool = false
var _players: Array[int] = []
var _db_ids: Dictionary = {}

signal session_rejected(reason: String)
signal start_refused(reason: String)


func add_player(peer_id: int) -> void:
	if not _players.has(peer_id):
		_players.append(peer_id)

	if player1_id == 0:
		player1_id = peer_id
	elif player2_id == 0 and peer_id != player1_id:
		player2_id = peer_id

	master_id = player1_id
	_broadcast_lobby_state()


func remove_player(peer_id: int) -> void:
	_players.erase(peer_id)
	_db_ids.erase(peer_id)

	if player1_id == peer_id:
		player1_id = player2_id
		player2_id = 0
	elif player2_id == peer_id:
		player2_id = 0

	master_id = player1_id
	layout_swapped = false

	if player1_id == 0 and player2_id == 0:
		master_id = 0

	_report_queue.clear()
	_report_duo_key = ""
	_report_attempts = 0

	_broadcast_lobby_state()


func swap_for(peer_id: int) -> void:
	if peer_id != master_id:
		return
	if player1_id == 0 or player2_id == 0:
		return

	var old_player1 := player1_id
	player1_id = player2_id
	player2_id = old_player1
	master_id = player1_id
	layout_swapped = not layout_swapped
	_broadcast_lobby_state()


func _broadcast_lobby_state() -> void:
	if multiplayer == null:
		return
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	apply_lobby_state.rpc(player1_id, player2_id, master_id, layout_swapped, _db_ids)


func _rpc_sender() -> int:
	if not multiplayer.is_server():
		return 0
	return multiplayer.get_remote_sender_id()


func _master_sender() -> int:
	var sender := _rpc_sender()
	if sender == 0 or (master_id != 0 and sender != master_id):
		return 0
	return sender


# --- RPC --------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func register_identity(account_id: int, _nickname: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0 or account_id <= 0:
		return

	for peer in _db_ids:
		if int(peer) != sender and int(_db_ids[peer]) == account_id:
			_reject_duplicate_account(sender, account_id)
			return

	_db_ids[sender] = account_id
	_broadcast_lobby_state()
	call_deferred("_flush_report_queue")


func _reject_duplicate_account(peer_id: int, account_id: int) -> void:
	push_warning("Compte %d déjà connecté : session du pair %d refusée." % [account_id, peer_id])
	remove_player(peer_id)
	notify_session_rejected.rpc_id(peer_id, "Ce compte est déjà connecté dans cette salle.")
	_disconnect_peer_later(peer_id)


func _disconnect_peer_later(peer_id: int) -> void:
	await get_tree().create_timer(0.25).timeout
	if not has_network_peer() or not multiplayer.is_server():
		return
	if multiplayer.get_peers().has(peer_id):
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)


@rpc("authority", "call_remote", "reliable")
func notify_session_rejected(reason: String) -> void:
	last_error = reason
	session_rejected.emit(reason)


func accounts_verified_distinct() -> bool:
	var first := account_id_for_peer(player1_id)
	var second := account_id_for_peer(player2_id)
	return first > 0 and second > 0 and first != second


func has_duplicate_accounts() -> bool:
	var first := account_id_for_peer(player1_id)
	var second := account_id_for_peer(player2_id)
	return first > 0 and second > 0 and first == second


@rpc("any_peer", "call_remote", "reliable")
func request_lobby_state() -> void:
	var sender := _rpc_sender()
	if sender == 0:
		return
	apply_lobby_state.rpc_id(sender, player1_id, player2_id, master_id, layout_swapped, _db_ids)


@rpc("any_peer", "call_remote", "reliable")
func request_swap() -> void:
	var sender := _rpc_sender()
	if sender != 0:
		swap_for(sender)


@rpc("authority", "call_remote", "reliable")
func apply_lobby_state(p1_id: int, p2_id: int, new_master_id: int, swapped: bool, db_ids: Dictionary) -> void:
	player1_id = p1_id
	player2_id = p2_id
	master_id = new_master_id
	layout_swapped = swapped

	_db_ids.clear()
	for peer in db_ids:
		var account_id := int(db_ids[peer])
		if account_id > 0:
			_db_ids[int(peer)] = account_id

	var local_id := multiplayer.get_unique_id()
	if local_id == p1_id:
		player_slot = 1
	elif local_id == p2_id:
		player_slot = 2
	else:
		player_slot = 0

	lobby_state_changed.emit(p1_id != 0, p2_id != 0, local_id == new_master_id, swapped)
	call_deferred("refresh_progress")


func account_id_for_peer(peer_id: int) -> int:
	if not _db_ids.has(peer_id):
		return 0
	return int(_db_ids[peer_id])


func duo_account_ids() -> Array[int]:
	var ids: Array[int] = []
	for peer in [player1_id, player2_id]:
		var account_id := account_id_for_peer(peer)
		if account_id > 0 and not ids.has(account_id):
			ids.append(account_id)
	ids.sort()
	if ids.size() != 2:
		return []
	return ids


func _duo_key() -> String:
	var ids := duo_account_ids()
	if ids.size() != 2:
		return ""
	return "%d-%d" % [ids[0], ids[1]]


func past_account_id() -> int:
	var past_id := account_id_for_peer(player2_id)
	if past_id > 0:
		return past_id
	var ids := duo_account_ids()
	return ids[0] if ids.size() == 2 else 0


func reset_lobby() -> void:
	_players.clear()
	_db_ids.clear()
	player1_id = 0
	player2_id = 0
	master_id = 0
	layout_swapped = false
	player_slot = 0
	room_code = ""
	reset_progress()


# --- Progression ------------------------------------------------------------

var selected_world: int = 0
var selected_level: int = 0
var selected_scene_code: String = ""

signal progress_updated

const SCENE_ORDER := [
	"world_one", "world_two", "world_three",
	"world_four", "world_five", "world_six",
	"world_seven", "world_eight", "world_nine",
]

const LEVEL_SCENES := {}

const DEFAULT_LEVELS := [
	{"ordinal": 1, "world_display_order": 1, "world_name": "Monde 1", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_one"},
	{"ordinal": 2, "world_display_order": 1, "world_name": "Monde 1", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_two"},
	{"ordinal": 3, "world_display_order": 1, "world_name": "Monde 1", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_three"},
	{"ordinal": 4, "world_display_order": 2, "world_name": "Monde 2", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_four"},
	{"ordinal": 5, "world_display_order": 2, "world_name": "Monde 2", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_five"},
	{"ordinal": 6, "world_display_order": 2, "world_name": "Monde 2", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_six"},
	{"ordinal": 7, "world_display_order": 3, "world_name": "Monde 3", "level_number": 1, "level_name": "Niveau 1", "scene_code": "world_seven"},
	{"ordinal": 8, "world_display_order": 3, "world_name": "Monde 3", "level_number": 2, "level_name": "Niveau 2", "scene_code": "world_eight"},
	{"ordinal": 9, "world_display_order": 3, "world_name": "Monde 3", "level_number": 3, "level_name": "Niveau 3", "scene_code": "world_nine"},
]

var max_reached_level: int = 0
var levels: Array = DEFAULT_LEVELS.duplicate(true)

const API_MAX_ATTEMPTS := 4
const API_RETRY_DELAY := 1.5

var _report_queue: Array[Dictionary] = []
var _report_busy := false
var _report_attempts := 0
var _report_duo_key := ""
var _progress_busy := false
var _progress_pending := false
var _progress_attempts := 0
var _progress_duo_key := ""


func reset_progress() -> void:
	max_reached_level = 0
	levels = DEFAULT_LEVELS.duplicate(true)
	selected_scene_code = ""
	selected_level = 0
	selected_world = 0
	_report_queue.clear()
	_report_busy = false
	_report_attempts = 0
	_report_duo_key = ""
	_progress_busy = false
	_progress_pending = false
	_progress_attempts = 0
	_progress_duo_key = ""


func available_ordinal() -> int:
	return maxi(1, max_reached_level + 1)


func level_info(world: int, level: int) -> Dictionary:
	for info in levels:
		if int(info.get("world_display_order", 0)) == world + 1 \
			and int(info.get("level_number", 0)) == level + 1:
			return info
	return {}


func level_info_for_scene(scene_code: String) -> Dictionary:
	for info in levels:
		if str(info.get("scene_code", "")) == scene_code:
			return info
	return {}


func world_levels(world: int) -> Array:
	var result: Array = []
	for info in levels:
		if int(info.get("world_display_order", 0)) == world + 1:
			result.append(info)
	return result


func has_world(world: int) -> bool:
	return not world_levels(world).is_empty()


func world_name(world: int) -> String:
	var list := world_levels(world)
	if list.is_empty():
		return "Monde %d" % (world + 1)
	return str(list[0].get("world_name", "Monde %d" % (world + 1)))


func scene_paths(scene_code: String) -> Array:
	if scene_code.is_empty():
		return []
	if LEVEL_SCENES.has(scene_code):
		return LEVEL_SCENES.get(scene_code, [])
	return [
		"res://Scenes/%s_present.tscn" % scene_code,
		"res://Scenes/%s_past.tscn" % scene_code,
	]


func has_scene(scene_code: String) -> bool:
	var paths := scene_paths(scene_code)
	if paths.size() < 2:
		return false
	return ResourceLoader.exists(str(paths[0])) and ResourceLoader.exists(str(paths[1]))


func scene_code_at(index: int) -> String:
	if index < 0 or index >= SCENE_ORDER.size():
		return ""
	return SCENE_ORDER[index]


func scene_index(scene_code: String) -> int:
	var idx := SCENE_ORDER.find(scene_code)
	if idx >= 0:
		return idx
	for i in range(levels.size()):
		if str(levels[i].get("scene_code", "")) == scene_code:
			return int(levels[i].get("ordinal", i + 1)) - 1
	return -1


func is_level_playable(world: int, level: int) -> bool:
	var info := level_info(world, level)
	if info.is_empty():
		return false
	return has_scene(str(info.get("scene_code", "")))


func is_level_unlocked(world: int, level: int) -> bool:
	var info := level_info(world, level)
	if info.is_empty():
		return false
	if not has_scene(str(info.get("scene_code", ""))):
		return false
	if info.has("available") and info.get("available") != null:
		return bool(info.get("available"))
	return int(info.get("ordinal", 0)) <= available_ordinal()


func is_world_unlocked(world: int) -> bool:
	if not has_world(world):
		return false
	for info in world_levels(world):
		if info.has("available"):
			if bool(info.get("available", false)):
				return true
		elif int(info.get("ordinal", 0)) <= available_ordinal():
			return true
	return false


func note_scene_reached(scene_code: String) -> void:
	var info := level_info_for_scene(scene_code)
	if info.is_empty():
		return
	var ordinal := int(info.get("ordinal", 0))
	if ordinal > max_reached_level:
		max_reached_level = ordinal
		progress_updated.emit()


func _ensure_placeholder_worlds() -> void:
	if has_world(2):
		return
	var codes := ["world_seven", "world_eight", "world_nine"]
	for n in range(1, 4):
		levels.append({
			"ordinal": 6 + n, "world_display_order": 3, "world_name": "Monde 3",
			"level_number": n, "level_name": "Niveau %d" % n,
			"scene_code": codes[n - 1], "available": false, "reached": false,
		})


func select_scene(scene_code: String) -> bool:
	if not has_scene(scene_code):
		return false
	selected_scene_code = scene_code
	var idx := scene_index(scene_code)
	selected_level = idx if idx >= 0 else 0
	var info := level_info_for_scene(scene_code)
	if not info.is_empty():
		selected_world = maxi(0, int(info.get("world_display_order", 1)) - 1)
	return true


func ensure_selected_scene() -> void:
	if not selected_scene_code.is_empty() and has_scene(selected_scene_code):
		return
	select_scene(latest_available_scene())


func latest_available_scene() -> String:
	var result := ""
	var first_playable := ""
	for info in levels:
		var scene_code := str(info.get("scene_code", ""))
		if not has_scene(scene_code):
			continue
		if first_playable.is_empty():
			first_playable = scene_code
		var unlocked := false
		if info.has("available"):
			unlocked = bool(info.get("available", false))
		else:
			unlocked = int(info.get("ordinal", 0)) <= available_ordinal()
		if unlocked:
			result = scene_code
	if not result.is_empty():
		return result
	return first_playable


# --- API de progression -----------------------------------------------------

func refresh_progress() -> void:
	if _progress_busy:
		_progress_pending = true
		return
	var ids := duo_account_ids()
	if not has_network_peer() or ids.size() != 2:
		_ensure_placeholder_worlds()
		return

	var key := "%d-%d" % [ids[0], ids[1]]
	if key != _progress_duo_key:
		if not _progress_duo_key.is_empty():
			_report_queue.clear()
			_report_duo_key = ""
		_progress_duo_key = key
		_progress_attempts = 0
		max_reached_level = 0
		levels = DEFAULT_LEVELS.duplicate(true)
		_ensure_placeholder_worlds()
		selected_scene_code = ""
		progress_updated.emit()

	_progress_busy = true
	var url := "%s/progress?player1_id=%d&player2_id=%d" % [LOBBY_URL, ids[0], ids[1]]
	var http := HTTPRequest.new()
	http.set_tls_options(tls_options())
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(_on_progress_fetched.bind(http, key))
	var err := http.request(url, [], HTTPClient.METHOD_GET)
	if err != OK:
		_progress_busy = false
		http.queue_free()


func _on_progress_fetched(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest, key: String) -> void:
	http.queue_free()

	var current_key := _duo_key()
	if key != current_key:
		_progress_busy = false
		_progress_attempts = 0
		_resume_pending_progress()
		return

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		if _is_transient_failure(result, response_code) and _progress_attempts < API_MAX_ATTEMPTS:
			_progress_attempts += 1
			_retry_progress_later()
			return
		push_warning("Progression indisponible (HTTP %d, résultat %d)." % [response_code, result])
		_finish_progress()
		return

	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		_finish_progress()
		return

	_progress_attempts = 0
	_progress_busy = false
	max_reached_level = maxi(max_reached_level, int(data.get("max_reached_level", 0)))
	var fetched = data.get("levels", [])
	if typeof(fetched) == TYPE_ARRAY and not fetched.is_empty():
		levels = fetched
	_ensure_placeholder_worlds()
	progress_updated.emit()
	_resume_pending_progress()


func _finish_progress() -> void:
	_progress_attempts = 0
	_progress_busy = false
	_ensure_placeholder_worlds()
	_resume_pending_progress()


func _retry_progress_later() -> void:
	await get_tree().create_timer(API_RETRY_DELAY).timeout
	_progress_busy = false
	refresh_progress()


func _resume_pending_progress() -> void:
	if _progress_pending:
		_progress_pending = false
		refresh_progress()


func report_level_completed(scene_code: String, time_ms: int) -> void:
	if scene_code.is_empty() or time_ms <= 0:
		return

	note_scene_reached(scene_code)

	if not has_network_peer() or not multiplayer.is_server():
		return
	if multiplayer.get_peers().is_empty():
		return

	var key := _duo_key()
	if not key.is_empty() and key != _report_duo_key:
		_report_queue.clear()
		_report_attempts = 0
		_report_duo_key = key
	_report_queue.append({"scene_code": scene_code, "time_ms": time_ms})
	_flush_report_queue()


func _flush_report_queue() -> void:
	if _report_busy or _report_queue.is_empty():
		return

	var ids := duo_account_ids()
	if ids.size() != 2:
		return

	var key := _duo_key()
	if not _report_duo_key.is_empty() and _report_duo_key != key:
		_report_queue.clear()
		_report_attempts = 0
		return
	_report_duo_key = key

	_report_busy = true
	var item: Dictionary = _report_queue.pop_front()
	var payload := {
		"player1_id": ids[0],
		"player2_id": ids[1],
		"scene_code": str(item.get("scene_code", "")),
		"past_player_id": past_account_id(),
		"time_ms": int(item.get("time_ms", 0)),
	}
	var http := HTTPRequest.new()
	http.set_tls_options(tls_options())
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(_on_completion_reported.bind(http, item))
	var err := http.request(
		LOBBY_URL + "/completions",
		["Content-Type: application/json"],
		HTTPClient.METHOD_POST,
		JSON.stringify(payload)
	)
	if err != OK:
		http.queue_free()
		_retry_or_drop_report(item, 0)


func _is_transient_failure(result: int, response_code: int) -> bool:
	if result != HTTPRequest.RESULT_SUCCESS:
		return true
	return response_code == 408 or response_code == 429 or response_code >= 500


func _retry_or_drop_report(item: Dictionary, response_code: int) -> void:
	if _report_attempts < API_MAX_ATTEMPTS:
		_report_attempts += 1
		_report_queue.push_front(item)
		_retry_flush_later()
		return
	_drop_report(response_code)


func _drop_report(response_code: int) -> void:
	_report_attempts = 0
	_report_busy = false
	push_warning("Impossible d'enregistrer la complétion (HTTP %d)." % response_code)
	call_deferred("_flush_report_queue")


func _retry_flush_later() -> void:
	await get_tree().create_timer(API_RETRY_DELAY).timeout
	_report_busy = false
	_flush_report_queue()


func _on_completion_reported(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest, item: Dictionary) -> void:
	http.queue_free()

	if result == HTTPRequest.RESULT_SUCCESS and response_code == 201:
		_report_attempts = 0
		var data = JSON.parse_string(body.get_string_from_utf8())
		if typeof(data) == TYPE_DICTIONARY:
			var reached := int(data.get("max_reached_level", 0))
			if reached > max_reached_level:
				max_reached_level = reached
				progress_updated.emit()
		_report_busy = false
		call_deferred("_flush_report_queue")
		return

	if _is_transient_failure(result, response_code):
		_retry_or_drop_report(item, response_code)
		return

	_drop_report(response_code)


# --- Navigation synchronisée ------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func request_scene_change(scene_path: String) -> void:
	var sender := _master_sender()
	if sender == 0:
		return
	change_scene_remote.rpc(scene_path)


@rpc("authority", "call_remote", "reliable")
func change_scene_remote(scene_path: String) -> void:
	if not scene_path.begins_with("res://"):
		return
	get_tree().change_scene_to_file(scene_path)


@rpc("any_peer", "call_remote", "reliable")
func request_start_game(scene_code: String) -> void:
	var sender := _master_sender()
	if sender == 0:
		return

	if not accounts_verified_distinct():
		var reason: String
		if has_duplicate_accounts():
			reason = "Les deux sessions utilisent le même compte."
		else:
			reason = "Vérification des comptes en cours, réessaie dans un instant."
		start_game_refused.rpc_id(sender, reason)
		return

	if not select_scene(scene_code):
		return
	start_game_remote.rpc(scene_code, GAME_SCENE)


@rpc("authority", "call_remote", "reliable")
func start_game_refused(reason: String) -> void:
	start_refused.emit(reason)


@rpc("authority", "call_remote", "reliable")
func start_game_remote(scene_code: String, scene_path: String) -> void:
	if not select_scene(scene_code):
		return
	get_tree().change_scene_to_file(scene_path)
