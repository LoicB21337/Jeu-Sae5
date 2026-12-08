extends Control
# Écran de connexion : permet au joueur de saisir son pseudo et son mot de passe.
# La vérification sera branchée sur la base de données.

@onready var pseudo_input: LineEdit = $HBoxContainer/VBoxContainer/pseudo_input
@onready var password_input: LineEdit = $HBoxContainer/VBoxContainer/password_input
@onready var status: Label = $HBoxContainer/VBoxContainer/status
@onready var login_button: Button = $HBoxContainer/VBoxContainer/login_button


func _ready() -> void:
	pseudo_input.grab_focus.call_deferred()


func _on_login_button_pressed() -> void:
	var pseudo := pseudo_input.text.strip_edges()
	var password := password_input.text

	if pseudo.is_empty() or password.is_empty():
		status.text = "Saisis un pseudo et un mot de passe."
		return

	# A FAIRE BD : vérifier les identifiants sur la BD.
	Session.player_name = pseudo
	status.text = "Connexion à venir (base de données)."


func _on_register_button_pressed() -> void:
	var pseudo := pseudo_input.text.strip_edges()
	var password := password_input.text

	if pseudo.is_empty() or password.is_empty():
		status.text = "Saisis un pseudo et un mot de passe."
		return

	# A FAIRE BD : créer le compte (pseudo unique + mot de passe hashé).
	status.text = "Création de compte à venir (base de données)."


func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://Scenes/main_menu.tscn")
