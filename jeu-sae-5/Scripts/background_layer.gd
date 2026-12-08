extends CanvasLayer
# Adapte le fond à la taille réelle du SubViewport de jeu.
# Parallax2D place ses calques par rapport au coin haut-gauche de la caméra :
# sans compensation, le fond reste calé sur une fenêtre 1280x720 et se décale
# dès que la résolution interne change.
#
# 1. On recentre le calque : la constante reproduit exactement le cadrage
#    d'origine en 1280x720 et le conserve aux autres résolutions.
# 2. Si l'écran est plus haut que prévu, on agrandit uniquement le ciel pour
#    qu'il couvre le bord supérieur (au zoom caméra 4, son centre est à
#    H/2 - 300 et sa demi-hauteur utile vaut 512 px en 1280x720). Les autres
#    calques ne sont pas mis à l'échelle : sinon l'herbe, dont le contenu est
#    placé haut dans sa texture, remonte par rapport au reste du décor.

const DESIGN_CENTER_OFFSET := Vector2(1.0, -124.0)
const SKY_CENTER_OFFSET := -300.0
const SKY_HALF_HEIGHT := 512.0

@onready var background: Node2D = $background
@onready var sky: Parallax2D = $background/ciel

var _sky_base_scale: Vector2


func _ready() -> void:
	_sky_base_scale = sky.scale

	get_viewport().size_changed.connect(_update_background)
	_update_background()


func _update_background() -> void:
	var size := get_viewport().get_visible_rect().size
	background.position = size * 0.5 + DESIGN_CENTER_OFFSET

	var cover_scale := maxf(1.0, (size.y * 0.5 + SKY_CENTER_OFFSET) / SKY_HALF_HEIGHT)
	sky.scale = _sky_base_scale * cover_scale
