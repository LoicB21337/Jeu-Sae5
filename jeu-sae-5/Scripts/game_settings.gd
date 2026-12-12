class_name GameSettings
extends Resource
# Réglages persistants du jeu, sauvegardés dans user://settings.tres.
# Chargés au démarrage par Session, enregistrés à chaque changement dans le menu.

const SAVE_PATH := "user://settings.tres"

@export var resolution: Vector2i = Vector2i(1280, 720)
@export var fullscreen: bool = false
@export var ui_scale: float = 1.0
@export var music_volume: float = 80.0
@export var sfx_volume: float = 80.0


# Charge les réglages enregistrés. À la première ouverture, la résolution
# interne par défaut est celle de l'écran détecté.
static func load_from_disk() -> GameSettings:
	if ResourceLoader.exists(SAVE_PATH):
		var resource := ResourceLoader.load(SAVE_PATH)
		if resource is GameSettings:
			return resource

	var settings := GameSettings.new()
	var screen_size := DisplayServer.screen_get_size()
	if screen_size.x > 0 and screen_size.y > 0:
		settings.resolution = screen_size
	return settings


func save_to_disk() -> void:
	var error := ResourceSaver.save(self, SAVE_PATH)
	if error != OK:
		push_warning("Impossible d'enregistrer les réglages : %s." % error_string(error))
