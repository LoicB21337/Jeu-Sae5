extends CanvasLayer

@onready var resume: Button = $CenterContainer/VBoxContainer/resume

func _ready() -> void:
	# Dans un navigateur, « Quitter » ne peut pas fermer l'onglet : le bouton est masqué.
	if OS.has_feature("web"):
		get_node("CenterContainer/VBoxContainer/quit").hide()
	visible = false


func _on_resume_pressed() -> void:
	visible = false
	get_parent().paused = false


func _on_setting_pressed() -> void:
	pass # Replace with function body.


# Retour au menu principal. En réseau, le joueur local quitte la salle : le
# serveur prévient alors l'autre joueur, qui revient au menu d'attente.
func _on_menu_pressed() -> void:
	get_parent().paused = false

	if Session.has_network_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null

	Session.reset_lobby()
	get_tree().change_scene_to_file(Session.MENU_SCENE)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _on_visibility_changed() -> void:
	if visible:
		resume.grab_focus()
