extends Node

var room_code: String


func _ready() -> void:
	var window := get_window()

	# Nécessaire pour que content_scale_size (menu Résolution) et
	# content_scale_factor (échelle de l'interface) soient pris en compte.
	# Sans ce mode, changer la résolution interne n'a aucun effet visible.
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT

	# Au démarrage, le jeu utilise la résolution de l'écran détecté.
	# (La sauvegarde des réglages viendra plus tard.)
	var screen_size := DisplayServer.screen_get_size()
	if screen_size.x > 0 and screen_size.y > 0:
		window.content_scale_size = screen_size
