extends Control
# Écran de connexion : pseudo + mot de passe, vérifiés par l'API.
# Le client passe par l'orchestrateur (Session.LOBBY_URL), qui relaie vers
# l'API services : la clé d'API ne quitte jamais le serveur.

@onready var pseudo_input: LineEdit = $HBoxContainer/VBoxContainer/pseudo_input
@onready var password_input: LineEdit = $HBoxContainer/VBoxContainer/password_input
@onready var status: Label = $HBoxContainer/VBoxContainer/status
@onready var login_button: Button = $HBoxContainer/VBoxContainer/login_button
@onready var register_button: Button = $HBoxContainer/VBoxContainer/register_button
@onready var back_button: Button = $HBoxContainer/VBoxContainer/back_button

# Requête HTTP créée à l'exécution : pas besoin de modifier la scène.
var http: HTTPRequest

# "login" ou "register" : action dont on attend la réponse.
var pending_action: String = ""

# Identifiants de la dernière demande (pour enchaîner inscription -> connexion).
var last_pseudo: String = ""
var last_password: String = ""


func _ready() -> void:
	http = HTTPRequest.new()
	http.timeout = 10.0
	add_child(http)
	http.request_completed.connect(_on_request_completed)
	pseudo_input.grab_focus.call_deferred()


func _on_login_button_pressed() -> void:
	_submit("login")


func _on_register_button_pressed() -> void:
	_submit("register")


func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")


# Vérifie la saisie puis envoie la requête correspondante.
func _submit(action: String) -> void:
	var pseudo := pseudo_input.text.strip_edges()
	var password := password_input.text

	if pseudo.is_empty() or password.is_empty():
		status.text = "Saisis un pseudo et un mot de passe."
		return
	if pseudo.length() < 3 or pseudo.length() > 20:
		status.text = "Le pseudo doit faire entre 3 et 20 caractères."
		return
	if password.length() < 8:
		status.text = "Le mot de passe doit faire au moins 8 caractères."
		return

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
		status.text = "Compte créé, connexion…"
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
	status.text = "Connecté : %s" % Session.player_name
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


func _set_busy(busy: bool, message: String) -> void:
	login_button.disabled = busy
	register_button.disabled = busy
	back_button.disabled = busy
	status.text = message
