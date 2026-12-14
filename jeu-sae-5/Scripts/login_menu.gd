extends Control
# Écran de connexion : onglets pour se connecter ou créer un compte.
# Les identifiants sont vérifiés par l'API via l'orchestrateur (Session.LOBBY_URL).

@onready var title: Label = $HBoxContainer/VBoxContainer/title
@onready var tabs: TabContainer = $HBoxContainer/VBoxContainer/Tabs

@onready var login_pseudo: LineEdit = $HBoxContainer/VBoxContainer/Tabs/Connexion/login_pseudo
@onready var login_password: LineEdit = $HBoxContainer/VBoxContainer/Tabs/Connexion/login_password
@onready var login_status: Label = $HBoxContainer/VBoxContainer/Tabs/Connexion/login_status
@onready var login_button: Button = $HBoxContainer/VBoxContainer/Tabs/Connexion/login_button

@onready var register_pseudo: LineEdit = $HBoxContainer/VBoxContainer/Tabs/Inscription/register_pseudo
@onready var register_password: LineEdit = $HBoxContainer/VBoxContainer/Tabs/Inscription/register_password
@onready var register_confirm: LineEdit = $HBoxContainer/VBoxContainer/Tabs/Inscription/register_confirm
@onready var register_status: Label = $HBoxContainer/VBoxContainer/Tabs/Inscription/register_status
@onready var register_button: Button = $HBoxContainer/VBoxContainer/Tabs/Inscription/register_button

@onready var account_panel: VBoxContainer = $HBoxContainer/VBoxContainer/account_panel
@onready var account_name: Label = $HBoxContainer/VBoxContainer/account_panel/account_row/account_name
@onready var logout_button: Button = $HBoxContainer/VBoxContainer/account_panel/logout_button
@onready var back_button: Button = $HBoxContainer/VBoxContainer/back_button

# Requête HTTP créée à l'exécution : pas besoin de modifier la scène.
var http: HTTPRequest

# "login" ou "register" : action dont on attend la réponse.
var pending_action: String = ""

# Onglet qui a lancé la demande : détermine où afficher le statut.
var flow_tab: String = "login"

# Identifiants de la dernière demande (pour enchaîner inscription -> connexion).
var last_pseudo: String = ""
var last_password: String = ""


func _ready() -> void:
	# Le titre accentué est mis ici pour garder des noms de nœuds sans accents.
	tabs.set_tab_title(1, "Créer un compte")

	http = HTTPRequest.new()
	http.set_tls_options(Session.tls_options())
	http.timeout = 10.0
	add_child(http)
	http.request_completed.connect(_on_request_completed)

	_apply_focus_style()
	_refresh_state()
	if Session.is_logged_in() and not Session.player_name.is_empty():
		logout_button.grab_focus.call_deferred()
	else:
		login_pseudo.grab_focus.call_deferred()


# Affiche soit les onglets (déconnecté), soit le bloc du compte connecté.
func _refresh_state() -> void:
	var connected := Session.is_logged_in() and not Session.player_name.is_empty()
	tabs.visible = not connected
	account_panel.visible = connected
	title.text = "MON COMPTE" if connected else "CONNEXION"

	if connected:
		account_name.text = Session.player_name
		login_status.text = ""
		register_status.text = ""


# Rend le focus clavier visible sur les boutons et les champs de saisie.
# Même rendu que le menu principal pour rester cohérent.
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


func _on_login_button_pressed() -> void:
	_submit("login")


func _on_register_button_pressed() -> void:
	var password := register_password.text
	if password != register_confirm.text:
		_set_status("register", "Les mots de passe ne correspondent pas.")
		return
	_submit("register")


# Vérifie la saisie puis envoie la requête correspondante.
func _submit(action: String) -> void:
	var pseudo: String
	var password: String

	if action == "login":
		pseudo = login_pseudo.text.strip_edges()
		password = login_password.text
	else:
		pseudo = register_pseudo.text.strip_edges()
		password = register_password.text

	if pseudo.is_empty() or password.is_empty():
		_set_status(action, "Saisis un pseudo et un mot de passe.")
		return
	if pseudo.length() < 3 or pseudo.length() > 20:
		_set_status(action, "Le pseudo doit faire entre 3 et 20 caractères.")
		return
	if password.length() < 8:
		_set_status(action, "Le mot de passe doit faire au moins 8 caractères.")
		return

	flow_tab = action
	pending_action = action
	last_pseudo = pseudo
	last_password = password
	_set_busy(true, "Connexion…" if action == "login" else "Création du compte…")
	_send_request(action, pseudo, password)


# Envoie réellement la requête (réutilisé pour l'enchaînement inscription -> connexion).
func _send_request(action: String, pseudo: String, password: String) -> void:
	var url: String = Session.LOBBY_URL + ("/login" if action == "login" else "/register")
	var body := JSON.stringify({"nickname": pseudo, "password": password})
	var err := http.request(url, ["Content-Type: application/json"], HTTPClient.METHOD_POST, body)
	if err != OK:
		_set_busy(false, "Impossible de contacter le serveur (erreur %d)." % err)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		_set_busy(false, "Serveur injoignable.")
		return

	var parsed = JSON.parse_string(body.get_string_from_utf8())
	var payload: Dictionary = {}
	if typeof(parsed) == TYPE_DICTIONARY:
		payload = parsed

	if pending_action == "login" and response_code == 200:
		_finish_login(payload)
		return

	# Inscription réussie : on se connecte directement avec les mêmes identifiants.
	if pending_action == "register" and response_code == 201:
		pending_action = "login"
		_set_status(flow_tab, "Compte créé, connexion…")
		_send_request("login", last_pseudo, last_password)
		return

	_set_busy(false, _error_message(response_code, payload))


func _finish_login(payload: Dictionary) -> void:
	var id := int(payload.get("player_id", 0))
	if id <= 0:
		_set_busy(false, "Réponse du serveur invalide.")
		return

	Session.player_id = id
	Session.player_name = str(payload.get("nickname", last_pseudo))
	Session.save_session()
	_set_status(flow_tab, "Connecté : %s" % Session.player_name)
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


# Traduit le code HTTP / le code d'erreur de l'API en message lisible.
func _error_message(code: int, payload: Dictionary) -> String:
	var error := str(payload.get("error", ""))
	match code:
		400:
			if error == "invalid_password":
				return "Mot de passe invalide (8 caractères minimum)."
			if error == "invalid_nickname":
				return "Pseudo invalide (3 à 20 caractères)."
			return "Pseudo ou mot de passe invalide."
		401:
			if error == "no_password":
				return "Ce compte n'a pas de mot de passe."
			return "Pseudo ou mot de passe incorrect."
		409:
			return "Ce pseudo est déjà pris."
		502, 503:
			return "Serveur de comptes injoignable."
		_:
			return "Erreur du serveur (%d)." % code


func _on_logout_button_pressed() -> void:
	Session.clear_session()
	login_password.clear()
	register_password.clear()
	register_confirm.clear()
	login_status.text = "Tu es déconnecté."
	register_status.text = ""
	flow_tab = "login"
	_refresh_state()
	login_pseudo.grab_focus.call_deferred()


func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


# Écrit le message dans le label de l'onglet d'origine de la demande.
func _set_status(tab: String, message: String) -> void:
	if tab == "register":
		register_status.text = message
	else:
		login_status.text = message


# Désactive les champs et boutons pendant une requête réseau.
func _set_busy(busy: bool, message: String) -> void:
	login_button.disabled = busy
	register_button.disabled = busy
	back_button.disabled = busy
	for field in [login_pseudo, login_password, register_pseudo, register_password, register_confirm]:
		field.editable = not busy
	_set_status(flow_tab, message)
