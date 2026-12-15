extends Control

# Place demandée pendant la requête au lobby : 1 pour créer, 2 pour rejoindre.
var pending_slot: int = 0

@onready var play: Button = $HBoxContainer/VBoxContainer/play
@onready var join: Button = $HBoxContainer/VBoxContainer/join
@onready var code_input: LineEdit = $HBoxContainer/VBoxContainer/code_input
@onready var status: Label = $HBoxContainer/VBoxContainer/status
@onready var http: HTTPRequest = $HTTPRequest
@onready var user_badge: PanelContainer = $UserBadge
@onready var user_name: Label = $UserBadge/Row/user_name
@onready var login_button: Button = $QuickActions/login

func _ready() -> void:
	# Dans un navigateur, « Quitter » ne peut pas fermer l'onglet : le bouton est masqué.
	if OS.has_feature("web"):
		get_node("HBoxContainer/VBoxContainer/quit").hide()
	# HTTPS : certificat vérifié selon Session.tls_options() (Let's Encrypt ou notre autorité).
	http.set_tls_options(Session.tls_options())
	play.grab_focus.call_deferred()
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	http.request_completed.connect(_on_room_response)

	# Sans timeout, un lobby qui ne répond pas laisse les boutons désactivés
	# indéfiniment. Le délai couvre le démarrage d'une salle Godot.
	http.timeout = 12.0

	_refresh_login_state()
	_apply_badge_style()
	_update_user_badge()

	# Affiche le motif d'un éventuel retour forcé (compte déjà utilisé…).
	# On le garde dans Session : le menu d'attente peut encore devoir l'afficher
	# si la déconnexion a été traitée juste avant son ouverture.
	if not Session.last_error.is_empty():
		status.text = Session.last_error

	if Session.is_logged_in():
		play.grab_focus.call_deferred()
	else:
		$QuickActions/login.grab_focus.call_deferred()


# Reprend le style du bouton du thème pour le badge, avec des marges internes.
func _apply_badge_style() -> void:
	var base := user_badge.get_theme_stylebox("normal", "Button")
	if base == null:
		return
	var badge_style := base.duplicate() as StyleBox
	badge_style.content_margin_left = 18
	badge_style.content_margin_top = 6
	badge_style.content_margin_right = 22
	badge_style.content_margin_bottom = 6
	user_badge.add_theme_stylebox_override("panel", badge_style)


# Affiche en haut à droite le joueur connecté (nom + point vert), ou rien.
func _update_user_badge() -> void:
	var logged_in: bool = Session.is_logged_in() and not Session.player_name.is_empty()
	user_badge.visible = logged_in
	if logged_in:
		user_name.text = Session.player_name
		login_button.tooltip_text = "Mon compte"
	else:
		login_button.tooltip_text = "Connexion"


# Met à jour les boutons selon l'état de connexion. Jouer et Rejoindre restent
# désactivés tant que le joueur n'a pas de compte connecté.
func _refresh_login_state() -> void:
	var logged_in: bool = Session.is_logged_in()
	play.disabled = not logged_in
	join.disabled = not logged_in
	code_input.editable = logged_in
	if logged_in:
		status.text = "Connecté : %s" % Session.player_name
	else:
		status.text = "Connecte-toi pour jouer."


# Rend le focus clavier visible sur les boutons et les champs de saisie.
# Le thème commun utilise un StyleBoxEmpty pour le focus : sans ça, on ne voit
# pas quel élément est sélectionné quand on navigue avec le clavier/manette.
func _apply_focus_style() -> void:
	var focus_style := StyleBoxFlat.new()
	focus_style.bg_color = Color(1.0, 0.86, 0.4, 0.12)
	focus_style.border_color = Color(1.0, 0.9, 0.55, 1.0)
	focus_style.set_border_width_all(3)
	focus_style.set_corner_radius_all(8)
	focus_style.set_expand_margin_all(1.0)

	# Un seul parcours de l'arbre : Button et LineEdit héritent tous deux de
	# Control, inutile de faire deux find_children récursifs.
	for node in find_children("*", "Control", true, false):
		if node is Button or node is LineEdit:
			(node as Control).add_theme_stylebox_override("focus", focus_style)


func _on_play_pressed() -> void:
	if not Session.is_logged_in():
		status.text = "Connecte-toi pour jouer."
		return
	Session.last_error = ""
	pending_slot = 1
	_set_busy(true, "Création de la salle…")
	var err := http.request(Session.LOBBY_URL + "/rooms", ["Content-Type: application/json"], HTTPClient.METHOD_POST, "{}")
	if err != OK:
		_fail("Impossible de contacter le lobby (erreur %d)." % err)


func _on_join_pressed() -> void:
	if not Session.is_logged_in():
		status.text = "Connecte-toi pour jouer."
		return
	Session.last_error = ""
	var code := code_input.text.strip_edges().to_upper()
	if code.is_empty():
		status.text = "Saisis un code de salle."
		return
	pending_slot = 2
	_set_busy(true, "Connexion à la salle %s…" % code)
	var err := http.request(Session.LOBBY_URL + "/rooms/%s/join" % code, ["Content-Type: application/json"], HTTPClient.METHOD_POST, "{}")
	if err != OK:
		_fail("Impossible de contacter le lobby (erreur %d)." % err)


func _on_room_response(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result == HTTPRequest.RESULT_TIMEOUT:
		_fail("Le lobby met trop de temps à répondre.")
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		_fail("Serveur de lobby injoignable.")
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if response_code != 200 or typeof(data) != TYPE_DICTIONARY:
		var reason := "erreur %d" % response_code
		if typeof(data) == TYPE_DICTIONARY and data.has("error"):
			reason = str(data["error"])
		_fail("Impossible de rejoindre : %s" % reason)
		return
	Session.room_code = data["code"]
	Session.player_slot = pending_slot
	status.text = "Salle %s : connexion au serveur de jeu…" % data["code"]
	_connect_game_server(str(data["host"]), int(data["port"]))


# WebSocket (et non plus ENet) : fonctionne aussi bien dans la version de bureau
# que dans la version web, et les deux peuvent jouer ensemble.
func _connect_game_server(host: String, port: int) -> void:
	var url: String = Session.game_server_url(host, port)
	var peer := WebSocketMultiplayerPeer.new()
	var tls: TLSOptions = Session.tls_options() if url.begins_with("wss://") else null
	var err := peer.create_client(url, tls)
	if err != OK:
		_fail("Impossible de créer le client (erreur %d)." % err)
		return
	multiplayer.multiplayer_peer = peer


func _on_connected() -> void:
	# Le lobby est rejoint : on attend le second joueur avant la sélection.
	get_tree().change_scene_to_file("res://Scenes/waiting_menu.tscn")


func _on_failed() -> void:
	_fail("Connexion au serveur de jeu échouée.")


# Le serveur a coupé la connexion (ex. compte déjà utilisé dans la salle).
func _on_server_disconnected() -> void:
	if Session.has_network_peer():
		multiplayer.multiplayer_peer = null
	var reason: String = Session.last_error
	if reason.is_empty():
		reason = "Connexion au serveur de jeu interrompue."
	_set_busy(false, reason)


func _fail(message: String) -> void:
	push_warning(message)
	_set_busy(false, message)


func _set_busy(busy: bool, message: String) -> void:
	var can_play: bool = Session.is_logged_in()
	play.disabled = busy or not can_play
	join.disabled = busy or not can_play
	status.text = message


func _on_login_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/login_menu.tscn")
  
  
func _on_scores_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/scores_menu.tscn")
  
  
func _on_setting_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/settings_menu.tscn")


func _on_quit_pressed() -> void:
	get_tree().quit()
